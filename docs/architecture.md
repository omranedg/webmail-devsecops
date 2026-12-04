# Architecture technique — Plateforme DevSecOps & Observabilité pour un Webmail

> Matières : *Application Security* · *Monitoring de l'expérience et supervision des performances*
> Statut : v1 (conception) — les éléments marqués **[EXT]** vont au-delà du cahier des charges.

---

## 1. Résumé

La plateforme protège et supervise un **Webmail Roundcube** sur tout son cycle de vie, avec une seule chaîne automatisée :

- **Avant le déploiement**, chaque commit, Pull Request ou mise à jour de `main` déclenche une pipeline **GitHub Actions**. Elle exécute les tests, la détection de secrets, le SAST, le SCA, l'analyse des Dockerfiles et le scan de l'image. Un **moteur de politique** (OPA/Conftest) décide ensuite de bloquer ou non selon la criticité des vulnérabilités.
- **Au déploiement**, l'image signée est déployée automatiquement dans un environnement de **production de test**, puis scannée en dynamique par **OWASP ZAP**.
- **Après le déploiement**, l'application est supervisée en continu : **métriques** (Prometheus), **logs** (Loki), **traces** (Tempo / OpenTelemetry) et **expérience utilisateur réelle** (Grafana Faro). Le tout est visualisé dans **Grafana**, et **Alertmanager** envoie les alertes.

Les résultats de sécurité alimentent la supervision (métriques, tableaux de bord, alertes), et la supervision pilote la sécurité du déploiement (contrôle post-déploiement, rollback). **Il s'agit d'une seule architecture, pas de deux projets juxtaposés.**

---

## 2. Contraintes et hypothèses

| Contrainte | Conséquence sur l'architecture |
|---|---|
| Poste unique : Windows 11 Famille, Ryzen 5 5600H (6 cœurs / 12 threads), **14 Go de RAM** | Les analyses lourdes tournent sur les **runners GitHub hébergés** (gratuits, hors du poste). Le poste n'héberge que l'application et la supervision, dans une **VM Ubuntu de 6 Go**. |
| Pas d'Hyper-V sur l'édition Famille | **Docker Engine dans une VM Ubuntu sous VMware Workstation** (plus léger que Docker Desktop). La stack a d'abord tourné dans WSL2 (plafond 8 Go), puis a été déplacée le 2026-12-03 pour ne pas dépendre de WSL ; WSL2 reste le poste d'édition. |
| Budget nul | Uniquement des outils open source ou gratuits. Le dépôt est **public** : Code Scanning (SARIF), push protection et runners hébergés sont alors gratuits. |
| Le cahier impose un dépôt Git, un déclenchement automatique, ZAP, k6/JMeter et Grafana | GitHub Actions, OWASP ZAP, k6, Grafana |
| Environnement de laboratoire | Messagerie **fermée** : aucun envoi vers Internet. Domaine fictif `lab.local`, TLS local. |

---

## 3. Vue d'ensemble

```mermaid
flowchart LR
    dev([Développeur]) -->|commit · PR · merge| repo[(Dépôt GitHub)]

    subgraph B1["Bloc 1 — Chaîne DevSecOps (runners GitHub hébergés)"]
        repo --> checks["Tests · Gitleaks · Semgrep<br/>Trivy · Hadolint"]
        checks --> build["Build image<br/>+ scan + SBOM"]
        build --> gate{"Politique<br/>OPA / Conftest"}
        gate -->|refus| blocked["PR bloquée<br/>+ rapport"]
        gate -->|accord| sign["Push GHCR<br/>+ signature Cosign"]
    end

    subgraph B2["Bloc 2 — Webmail en production de test (poste, VM webmail)"]
        runner["Runner auto-hébergé"] --> app["WAF → Roundcube → PostgreSQL<br/>+ serveur de messagerie"]
        zap["OWASP ZAP"] --> app
        k6["k6"] --> app
    end

    subgraph B3["Bloc 3 — Analyse, visualisation, alerting"]
        tsdb["Prometheus · Loki · Tempo"] --> grafana["Grafana"]
        tsdb --> am["Alertmanager"] --> notif(["Discord · e-mail"])
        dd["DefectDojo"]
    end

    sign --> runner
    app -->|métriques · logs · traces · RUM| tsdb
    checks -->|rapports| dd
    zap -->|rapport| dd
    dd -->|métriques de vulnérabilités| tsdb
```

Les trois blocs correspondent exactement à l'architecture fonctionnelle du cahier des charges :

| Bloc du cahier | Contenu dans cette architecture |
|---|---|
| 1. Développement et gestion du code source | GitHub, GitHub Actions, PHPUnit, Gitleaks, Semgrep, Trivy, Hadolint, Docker, GHCR, Cosign, OPA/Conftest, ZAP, déploiement |
| 2. Application Webmail en production de test | Nginx + ModSecurity, Roundcube + plugins maison, PostgreSQL, docker-mailserver, exporters, Alloy, OpenTelemetry, Faro |
| 3. Analyse, visualisation et alerting | Prometheus, Loki, Tempo, Grafana, Alertmanager, DefectDojo, rapports |

---

## 4. Application cible

### 4.1 Choix : Roundcube + plugin maison + docker-mailserver

| Option du cahier | Décision | Raison |
|---|---|---|
| Webmail développé from scratch | Écarté | Peu réaliste, peu de surface d'analyse SCA, beaucoup de temps passé sur du fonctionnel au lieu de la sécurité et de la supervision |
| **Roundcube** | **Retenu** | Webmail PHP de référence, image Docker officielle, historique de CVE réel (le SCA a donc du sens), architecture de plugins documentée |
| SnappyMail | Alternative | Plus léger, mais moins d'historique de vulnérabilités à exploiter dans la démonstration |
| Proton Mail | Écarté | Seul le client web est open source, le backend ne s'auto-héberge pas |

**Pourquoi un plugin maison ?** Le scénario de validation exige d'« introduire volontairement une vulnérabilité dans le code source ». On ne modifie pas le cœur de Roundcube : on écrit un **plugin métier `mail_notes`** (notes privées attachées à un e-mail, stockées en base). C'est notre code. Il présente une vraie surface d'attaque (requêtes SQL, rendu HTML, identifiants d'objets, CSRF), permettant de démontrer SQLi, XSS, IDOR ou secret en dur. Il est aussi testé par PHPUnit.

Un second plugin, **`observability`**, instrumente Roundcube : spans OpenTelemetry autour des actions clés (connexion, liste, lecture, envoi), plus l'injection du SDK **Grafana Faro** pour mesurer l'expérience côté navigateur.

### 4.2 Architecture d'exécution

```mermaid
flowchart TB
    user(["Navigateur<br/>(+ SDK Faro)"])

    subgraph edge["réseau edge"]
        waf["Nginx + ModSecurity v3 + OWASP CRS<br/>TLS · statiques · FastCGI"]
    end

    subgraph backend["réseau backend (interne)"]
        rc["Roundcube (php-fpm)<br/>plugins : mail_notes · observability<br/>ext. OpenTelemetry"]
        db[("PostgreSQL")]
        mail["docker-mailserver<br/>Postfix (SMTP) · Dovecot (IMAP)"]
    end

    subgraph obs["réseau observability"]
        alloy["Grafana Alloy"]
        exporters["exporters"]
    end

    user -->|"HTTPS :443"| waf -->|"FastCGI :9000"| rc
    rc --> db
    rc -->|"IMAP 993 · SMTP 587"| mail
    rc -.->|"OTLP traces"| alloy
    user -.->|"Faro (RUM)"| alloy
    exporters -.-> waf & rc & db & mail
```

- **Nginx + ModSecurity v3 + OWASP Core Rule Set** (image officielle CRS) est à la fois le serveur web et le WAF. Il démarre en mode `DetectionOnly`, puis passe en blocage après réglage des exclusions propres au webmail (corps de message, composition).
- **Roundcube php-fpm** : l'image est construite par la pipeline, à partir de l'image officielle épinglée par digest, et ajoute les plugins et l'extension OpenTelemetry. Le conteneur tourne sans root, avec des limites mémoire et CPU.
- **PostgreSQL** : la même technologie que DefectDojo, donc une seule compétence d'exploitation et un seul type d'exporter.
- **docker-mailserver** : Postfix + Dovecot. ClamAV, SpamAssassin et Fail2ban sont désactivés pour économiser la RAM. Les comptes de test sont créés par un script.
- **Segmentation réseau** : seul le WAF est exposé. La base et la messagerie restent sur un réseau interne. Les interfaces d'administration (Grafana, Prometheus, DefectDojo) écoutent uniquement sur `127.0.0.1`.

---

## 5. Bloc 1 — Chaîne DevSecOps

### 5.1 Déclencheurs

| Évènement | Ce qui s'exécute | Où |
|---|---|---|
| `push` sur une branche de travail | Contrôles rapides : tests, secrets, SAST, SCA, IaC (non bloquants sauf secrets) | Runners GitHub hébergés |
| `pull_request` vers `main` | Pipeline complète + environnement **éphémère** (smoke test, **ZAP baseline**, k6 smoke) → **politique bloquante** + commentaire de PR | Runners GitHub hébergés |
| `push` sur `main` (merge) | Pipeline complète → image poussée sur GHCR, **signée** (Cosign), **SBOM attesté**, **provenance SLSA** → en parallèle : **ZAP complet authentifié** (gate 3) et **déploiement en production de test** (signature vérifiée, smoke test, k6 contre le SLO) → rollback automatique si l'un échoue → publication des résultats | Hébergés puis **runner auto-hébergé** |
| `schedule` (nuit) **[EXT]** | Re-scan Trivy de l'image *déployée* (nouvelles CVE sans changement de code, catalogue CISA KEV) → ticket GitHub si bloquant ; ZAP complet | Runners hébergés |
| `schedule` (hebdo) **[EXT]** | OpenSSF Scorecard : note des pratiques de sécurité du dépôt (onglet Security, badge) | Runners hébergés |
| `workflow_dispatch` | Test de charge k6 (`load-test.yml` : smoke, load, stress, spike, soak), ZAP complet à la demande (`dast-full.yml`) | Runner auto-hébergé ou éphémère |
| Pre-commit (poste du dév.) **[EXT]** | Gitleaks + Semgrep + lint avant même le commit (*shift left*) | Poste |

La branche `main` est **protégée** : PR obligatoire, check `security-gate` requis, pas de push direct.

### 5.2 Étapes de la pipeline

```mermaid
flowchart LR
    T(["push / PR / main"]) --> Q["Qualité & tests<br/>php -l · PHPUnit"]
    T --> S["Secrets<br/>Gitleaks"]
    T --> A["SAST<br/>Semgrep"]
    T --> C["SCA<br/>Trivy fs"]
    T --> I["Dockerfile / IaC<br/>Hadolint · Trivy config<br/>Conftest Compose"]
    T --> B["Build image<br/>Trivy image + SBOM"]
    B --> E["Env. éphémère<br/>smoke · ZAP baseline · k6"]
    Q & S & A & C & I & E --> G1{"security-gate<br/>(OPA / Conftest)"}
    G1 -->|refus| X1(["Échec + commentaire PR"])
    G1 -->|main| P["Signature Cosign<br/>SBOM attesté · SLSA<br/>tag main"]
    P --> Z["ZAP complet authentifié<br/>(env. éphémère, même digest)"]
    P --> D["Déploiement prod de test<br/>cosign verify"]
    D --> V["Smoke + k6<br/>SLO p95 < 800 ms"]
    V -->|dégradation| RB(["Rollback<br/>+ annotation Grafana"])
    Z --> G3{"Gate 3"}
    G3 -->|refus| RB
    V & G3 -->|OK| R(["Publication<br/>DefectDojo · Pushgateway · DORA"])
```

Mise en œuvre (`.github/workflows/devsecops.yml`) :

- **Une seule décision avant livraison** : le job `security-gate` attend les analyses statiques *et* l'environnement éphémère ; la politique (`security/policy/gate.rego`) voit tous les constats normalisés d'un coup. Les gates 1 et 2 de la conception sont donc fusionnées, ce qui évite un second passage de Conftest.
- **Image immuable** : sur `main`, l'image est poussée sous `sha-<commit>` *avant* la décision (pour être scannée et testée telle quelle), mais seule la signature posée *après* la décision la rend déployable : le déploiement vérifie la signature (`cosign verify`) et l'attestation SBOM, une image non signée n'est jamais démarrée.
- **ZAP complet sur un environnement éphémère, pas sur la prod de test** : le scan actif soumet des formulaires, envoie des e-mails et crée des notes ; on évite de polluer les données de la prod de test et on scanne exactement le digest signé. Il tourne en parallèle du déploiement ; s'il trouve des constats bloquants (gate 3), le job `rollback-dast` revient à la version précédente.
- **Vérification post-déploiement** (`scripts/deploy/deploy.sh`) : page de connexion, smoke test fonctionnel, puis k6 avec le SLO de latence (p95 < 800 ms) comme seuil ; un échec déclenche `scripts/deploy/rollback.sh`, une annotation Grafana et les métriques DORA (`deploy_runs_total{result="rollback"}`, temps de rétablissement).
- **Réutilisable** : `dast-full.yml` (appelé par la pipeline et par le scan nocturne), `load-test.yml` (k6 à la demande), `nightly.yml` (re-scan), `scorecard.yml`.

| Étape | Outil | Sortie | Niveau |
|---|---|---|---|
| Lint + tests unitaires | `php -l`, **PHPUnit** (plugin `mail_notes`) | JUnit | Socle |
| Détection de secrets | **Gitleaks** (historique complet sur PR) + push protection GitHub | SARIF | Socle |
| SAST | **Semgrep** (règles `p/php`, `p/owasp-top-ten` + **règles maison** pour l'API Roundcube) | SARIF | Socle |
| SAST par analyse de flux (taint) | Psalm `--taint-analysis` | SARIF | [EXT] |
| SCA | **Trivy** (`composer.lock`) + **Dependabot** (PR de mise à jour automatiques) | JSON, SARIF | Socle (+EXT) |
| Dockerfile / IaC | **Hadolint**, **Trivy config** (compose, Dockerfile) | SARIF | [EXT] |
| Scan d'image | **Trivy image** | JSON | Socle |
| SBOM | Trivy → **CycloneDX** (attaché à l'image) | CycloneDX | [EXT] |
| Politique Compose | **Conftest** (`security/policy/compose`, règles CMP-001 à CMP-009 : digest, ports, privilèges, socket Docker…) | JSON → gate | [EXT] |
| Signature | **Cosign** *keyless* (OIDC GitHub, sans clé stockée) | signature + attestation | [EXT] |
| Provenance | **SLSA** (`actions/attest-build-provenance`, vérifiable par `gh attestation verify`) | attestation in-toto | [EXT] |
| Performance | **k6** : smoke en CI, SLO après déploiement, profils load/stress/spike/soak à la demande | JSON + Prometheus | Socle |
| DAST | **OWASP ZAP** : *baseline* (passif) sur PR ; *full* authentifié (Automation Framework) sur `main` | JSON, HTML, SARIF | Socle |
| Décision | **OPA / Conftest** (politique en Rego) | verdict + résumé | Socle |
| Rapport | Résumé de job, **commentaire automatique sur la PR**, onglet Security de GitHub, DefectDojo | — | Socle |

### 5.3 Gestion des vulnérabilités et règles de décision automatiques

Tous les rapports sont **normalisés** dans un format commun (`scanner, règle, sévérité, fichier, correctif disponible, CVE`) par un script, puis évalués par la politique Conftest. Les seuils sont versionnés dans `security/policy/` et revus comme du code.

| Condition | `push` branche | PR → `main` | `main` / prod de test |
|---|---|---|---|
| Secret détecté | ❌ bloquant | ❌ bloquant | ❌ bloquant |
| SAST critique / haute | ⚠️ avertissement | ❌ bloquant | ❌ bloquant |
| SAST moyenne | ℹ️ info | ⚠️ commentaire PR | ⚠️ ticket DefectDojo (SLA 90 j) |
| SCA / image critique **avec correctif** | ⚠️ | ❌ bloquant | ❌ bloquant |
| SCA / image haute **avec correctif** | ℹ️ | ❌ bloquant | ❌ bloquant |
| CVE **sans correctif** disponible | ℹ️ | ⚠️ | ⚠️ + acceptation de risque requise |
| CVE présente dans le catalogue **CISA KEV** (exploitée activement) **[EXT]** | ❌ | ❌ | ❌ |
| Dockerfile / IaC haute | ⚠️ | ❌ bloquant | ❌ bloquant |
| DAST haute | — | ❌ bloquant | ❌ **rollback** |
| DAST moyenne | — | ⚠️ | ⚠️ ticket |
| Faible / informatif | ℹ️ | ℹ️ | rapport seulement |

- **Exceptions (acceptation de risque)** : `security/exceptions.yaml` liste l'identifiant du constat, sa justification, son responsable et sa **date d'expiration**. Une exception expirée redevient bloquante automatiquement.
- **SLA de correction** (dans DefectDojo) : critique 7 j · haute 30 j · moyenne 90 j · faible au mieux.
- **DefectDojo [EXT]** centralise tous les scanners : déduplication, suivi d'état, SLA, acceptations de risque, rapports consolidés. Il tourne dans la VM à la demande (profil Compose `vuln`, `deploy/compose.vuln.yml`), et les imports passent par son API depuis le runner auto-hébergé (`scripts/defectdojo-import.sh`, ré-import idempotent par engagement « CI/CD <branche> »).

### 5.4 Chaîne d'approvisionnement logicielle [EXT]

Images de base **et** images Compose épinglées par **digest** (contrôlé par la politique CMP-001) · actions GitHub épinglées par **SHA** · Dependabot sur `composer`, `docker`, `docker-compose` et `github-actions` · SBOM CycloneDX attesté sur chaque image · **provenance SLSA** · signature **Cosign** vérifiée (`cosign verify`) **avant** chaque déploiement · **OpenSSF Scorecard** chaque semaine. Une image non signée par la pipeline n'est jamais déployée.

---

## 6. Bloc 2 — Environnement d'exécution instrumenté

### 6.1 Collecte

```mermaid
flowchart LR
    subgraph sources["Sources"]
        host["Hôte Docker (VM)"]
        ctr["Conteneurs"]
        mw["Nginx · php-fpm · PostgreSQL<br/>Postfix · Dovecot"]
        rc["Roundcube (OTel)"]
        br["Navigateur (Faro)"]
        k6s["k6"]
        ci["Pipeline"]
    end

    host -->|node_exporter| prom
    ctr -->|cAdvisor| prom
    mw -->|exporters| prom
    bb["blackbox_exporter<br/>HTTP · IMAP · SMTP · TLS"] --> prom
    k6s -->|remote write| prom
    ci -->|Pushgateway| prom

    ctr -->|logs stdout| alloy["Grafana Alloy"]
    rc -->|OTLP| alloy
    br -->|Faro| alloy
    alloy --> loki[("Loki")]
    alloy --> tempo[("Tempo")]
    tempo -->|span metrics| prom[("Prometheus")]

    prom & loki & tempo --> graf["Grafana"]
```

| Signal | Collecte | Stockage | Ce qu'on mesure |
|---|---|---|---|
| **Infrastructure** | node_exporter, **cAdvisor** | Prometheus | CPU, RAM, disque, réseau, par hôte et **par conteneur** |
| **Middleware** | nginx, php-fpm, postgres et postfix exporters ; métriques Dovecot | Prometheus | Req/s, connexions, file php-fpm, requêtes lentes, cache hit, file d'attente mail |
| **Applicatif (RED)** | logs Nginx JSON, span metrics de Tempo | Prometheus / Loki | Débit, erreurs, durée **par action Roundcube** (`login`, `mail/list`, `mail/show`, `mail/send`) |
| **Logs** | Grafana **Alloy** (logs Docker) | **Loki** | Accès Nginx, audit ModSecurity, Roundcube (`errors`, `userlogins`), Postfix/Dovecot |
| **Traces** | Extension + SDK **OpenTelemetry PHP** (auto-instrumentation PDO + spans du plugin) → OTLP | **Tempo** | Parcours d'une requête : WAF → PHP → SQL ; `trace_id` dans les logs pour la corrélation |
| **Expérience réelle (RUM)** **[EXT]** | SDK **Grafana Faro** injecté par le plugin | Loki | Core Web Vitals (LCP, INP, CLS), erreurs JavaScript, temps de chargement par page |
| **Synthétique** | **blackbox_exporter** ; parcours k6 planifié **[EXT]** | Prometheus | Disponibilité, expiration TLS, bannières IMAP/SMTP, parcours connexion → lecture → envoi |
| **Charge** | **k6** (`experimental-prometheus-rw`) | Prometheus | Latence p95/p99, débit, erreurs sous charge, seuils SLO dans le script |
| **Pipeline / sécurité** **[EXT]** | Pushgateway (`appsec_findings{severity,scanner}`, `gate_decision`) | Prometheus | Tendance des vulnérabilités, décisions du gate, déploiements |

---

## 7. Bloc 3 — Analyse, visualisation et alerting

### 7.1 Tableaux de bord Grafana (provisionnés en code)

1. **Vue d'ensemble** : disponibilité, SLO, alertes actives, dernière version déployée.
2. **Infrastructure** : CPU, RAM, disque et réseau de l'hôte et de chaque conteneur.
3. **Performances applicatives** : RED par action, php-fpm, PostgreSQL, traces lentes (lien vers Tempo).
4. **Expérience utilisateur** **[EXT]** : Web Vitals, erreurs JS, Apdex, parcours synthétique.
5. **Messagerie** : file Postfix, mails remis / différés / rejetés, connexions IMAP.
6. **Sécurité** : vulnérabilités par sévérité et scanner, décisions du gate, alertes ZAP, blocages WAF par règle, échecs d'authentification.
7. **Tests de charge k6**.
8. **SLO & budget d'erreur** **[EXT]**.

Chaque déploiement crée une **annotation Grafana** (commit, digest d'image) **[EXT]** : on voit immédiatement si une régression de performance coïncide avec une version.

### 7.2 Règles de déclenchement

| Alerte | Source | Condition | Sévérité |
|---|---|---|---|
| `WebmailIndisponible` | blackbox | `probe_success == 0` pendant 2 min | critique |
| `TauxErreurs5xxEleve` | Nginx | > 5 % sur 5 min | critique |
| `LatenceP95Elevee` | Nginx / spans | p95 > 1 s sur 5 min | avertissement |
| `SLOBurnRateRapide` **[EXT]** | Prometheus | consommation du budget d'erreur × 14,4 (fenêtres 1 h et 5 min) | critique |
| `CPUConteneurEleve` | cAdvisor | > 85 % de la limite sur 10 min | avertissement |
| `MemoireConteneurEleve` | cAdvisor | > 90 % de la limite sur 5 min | avertissement |
| `DisquePlein24h` | node_exporter | `predict_linear` < 0 à 24 h | avertissement |
| `FileMailBloquee` | postfix exporter | > 50 messages pendant 10 min | avertissement |
| `ForceBruteSuspectee` | Loki (règle) | > 10 échecs de connexion/min depuis une même IP | critique · sécurité |
| `AttaqueWAF` | Loki (audit ModSecurity) | > 50 requêtes bloquées en 5 min | avertissement · sécurité |
| `NouvelleVulnCritique` **[EXT]** | Pushgateway | hausse de `appsec_findings{severity="critical"}` | critique · sécurité |
| `AnomalieTrafic` **[EXT]** | Prometheus | score z du débit ou de la latence > 3 (base 1 h) pendant 10 min | avertissement |
| `ExperienceDegradee` **[EXT]** | Faro / Loki | LCP p75 > 4 s | avertissement |
| `CertificatTLSExpire` | blackbox | expiration < 14 jours | avertissement |

**Routage Alertmanager :**
- `critique` → Discord `#alertes-critiques` + e-mail.
- `avertissement` → Discord `#alertes`.
- `sécurité` → Discord `#securite`.
- **Inhibition** : `WebmailIndisponible` masque les alertes de latence et d'erreurs qui en découlent.
- Regroupement par `alertname` et `service`. Silences pendant les tests de charge planifiés.
- L'e-mail d'alerte arrive dans une boîte `admin@lab.local`, lisible **dans le webmail lui-même**. Discord reste le canal indépendant si la messagerie tombe.

### 7.3 Objectifs de service (SLO) **[EXT]**

| SLO | Objectif |
|---|---|
| Disponibilité (sonde page de connexion) | ≥ 99,5 % sur 7 jours glissants |
| Latence | 95 % des requêtes < 800 ms (hors pièces jointes) |
| Erreurs | < 1 % de réponses 5xx |
| Expérience (Core Web Vitals, seuils « bon ») | LCP p75 < 2,5 s · INP p75 < 200 ms · CLS p75 < 0,1 |

### 7.4 Détection d'anomalies

- **Socle** : règles PromQL de score z, `(x − moyenne_1h) / écart-type_1h`, sur le débit, la latence et le taux d'erreurs. Ajout de `predict_linear` pour les ressources qui se saturent.
- **[EXT]** : un petit détecteur Python (Isolation Forest) qui interroge l'API Prometheus et expose son score d'anomalie en métrique.

### 7.5 Rapports

Rapport consolidé DefectDojo (HTML/PDF) · rapport ZAP HTML · SARIF dans l'onglet Security de GitHub · SBOM CycloneDX · rapport HTML k6 · commentaire de synthèse sur chaque PR · captures des tableaux de bord.

---

## 8. Intégration des deux modules

Ce qui fait de la plateforme **un seul système** :

1. **Sécurité → supervision** : chaque exécution de pipeline publie ses constats en métriques (Pushgateway). Le tableau de bord Sécurité et l'alerte `NouvelleVulnCritique` vivent dans le même Grafana et le même Alertmanager que la performance.
2. **DAST et charge contre l'environnement supervisé** : les scans ZAP et les tirs k6 visent la production de test réelle. On *voit* l'attaque (pics 4xx, blocages WAF, audit ModSecurity) et la charge (CPU, RAM, latence) dans les mêmes tableaux de bord.
3. **Supervision → sécurité du déploiement** : après chaque déploiement, la pipeline interroge Prometheus. Si le taux d'erreurs ou la latence sortent du SLO, **rollback automatique** vers le digest précédent.
4. **Détection en exécution** : WAF, échecs d'authentification (force brute) et, en option, **Falco** passent par Loki puis Alertmanager, comme les incidents de performance.
5. **Sécurité continue** : re-scan nocturne de l'image *réellement déployée*. Une CVE publiée après la mise en production déclenche une alerte.
6. **Traçabilité de bout en bout** : `service.version` = digest de l'image dans les traces, `trace_id` dans les logs, annotation de déploiement dans Grafana. Un incident se rattache ainsi à un commit.

---

## 9. Environnements et placement

| Environnement | Où | Rôle |
|---|---|---|
| Développement | Poste : édition dans WSL2, exécution dans la VM `webmail` (Docker Compose) | Développement du plugin et des configurations |
| CI éphémère | Runners GitHub hébergés | Tous les scans statiques, build, environnement jetable + ZAP baseline sur PR |
| **Production de test** | VM `webmail` sur le poste, via **runner GitHub auto-hébergé** | Déploiement continu depuis `main`, supervision, ZAP complet, tests de charge |
| *Option* | VM cloud (crédits étudiants) | Mêmes fichiers Compose, seule la machine du runner change |

**Profils Docker Compose** pour tenir dans la VM (6 Go) : `app` et `obs` toujours actifs ; `vuln` (DefectDojo) et `scan` (ZAP, k6) à la demande.

| Ensemble | RAM estimée |
|---|---|
| Application (WAF, Roundcube, PostgreSQL, messagerie) | ~0,7 Go |
| Observabilité (Prometheus, Loki, Tempo, Alloy, Grafana, Alertmanager, exporters, cAdvisor) | ~1,5 Go |
| DefectDojo (profil `vuln`) | ~1,5–2 Go |
| Runner + ZAP ou k6 pendant un scan | ~1,5 Go |
| **Pic total** | **~5,5 Go** sur une VM de 6 Go (mesuré : ~2,4 Go pour `app` + `obs`) ; la VM peut passer à 8 Go si les profils `vuln` et `scan` tournent ensemble |

SonarQube (≥ 2 Go, Elasticsearch) n'est **pas** hébergé localement. Si une analyse qualité est souhaitée, on utilise SonarQube Cloud, gratuit pour les dépôts publics **[EXT]**.

---

## 10. Sécurité de la plateforme elle-même

- **Runner auto-hébergé sur dépôt public** : c'est le risque principal (une PR externe pourrait exécuter du code sur le poste). Mesures : les jobs `self-hosted` ne s'exécutent **que** sur `push` vers `main`, `schedule` ou `workflow_dispatch`, **jamais** sur `pull_request`. L'approbation est obligatoire pour tout contributeur externe. Le runner tourne sous un utilisateur non administrateur dans la VM `webmail` et l'espace de travail est nettoyé après chaque job.
- **Isolation de l'hôte** : la VM n'accepte que SSH depuis le poste (`ufw`) ; les ports de la stack restent sur son 127.0.0.1 et Windows y accède par un tunnel SSH. La VM n'a aucun identifiant GitHub : elle récupère le code public par `git pull`.
- **Moindre privilège** : permissions `GITHUB_TOKEN` minimales, déclarées par job. Cosign *keyless* via OIDC, donc aucune clé de signature stockée.
- **Secrets** : GitHub Secrets et fichiers `.env` hors dépôt (`.gitignore`), protégés par Gitleaks en pre-commit et en CI. Aucun mot de passe par défaut sur Grafana ni DefectDojo.
- **Conteneurs durcis** : utilisateur non-root, `no-new-privileges`, système de fichiers en lecture seule quand c'est possible, limites CPU et mémoire (elles servent aussi aux alertes).
- **Vulnérabilités volontaires** : uniquement sur des branches `demo/*`, jamais laissées sur `main`. L'environnement n'est pas exposé à Internet.

---

## 11. Choix technologiques et justification

| Besoin | Choix | Alternatives écartées | Justification |
|---|---|---|---|
| Dépôt + CI/CD | **GitHub + GitHub Actions** | GitLab CE auto-hébergé, Jenkins | Runners hébergés gratuits (le poste reste libre), SARIF natif, écosystème d'actions officielles pour Semgrep, ZAP, Trivy et Gitleaks. GitLab CE et Jenkins consommeraient 2 à 4 Go sur le poste. |
| SAST | **Semgrep CE** | SonarQube, Psalm seul | Rapide, support PHP, règles personnalisées en YAML lisibles (règles propres à Roundcube), sortie SARIF. SonarQube est trop lourd en local. |
| SCA + image + IaC + SBOM | **Trivy** (+ Dependabot) | OWASP Dependency-Check, Snyk | Un seul outil pour 4 usages, base hors ligne, rapide. Dependency-Check est lent et dépend d'une clé NVD ; Snyk est un SaaS limité. |
| Secrets | **Gitleaks** (+ push protection) | TruffleHog | Léger, s'utilise en pre-commit et en CI, configuration simple. TruffleHog reste une option pour vérifier si un secret est encore actif. |
| DAST | **OWASP ZAP** | Burp (payant), Nuclei | Imposé par le cahier. L'Automation Framework permet des scans authentifiés reproductibles en CI. |
| Politique de blocage | **OPA / Conftest** | Script maison | Politique as code standard de l'industrie, testable, lisible, indépendante des scanners. |
| Gestion des vulnérabilités | **DefectDojo** | Onglet Security de GitHub seul | Multi-scanners, déduplication, SLA, acceptation de risque, rapports. GitHub Security reste la vue développeur. |
| WAF | **ModSecurity v3 + OWASP CRS** | Coraza, CrowdSec | Jeu de règles de référence et image officielle prête à l'emploi. Coraza (même CRS) est l'alternative moderne ; CrowdSec est une option de remédiation comportementale. |
| Métriques | **Prometheus** | Zabbix, InfluxDB | Modèle pull, PromQL, exporters pour chaque composant, sortie native de k6, standard avec Grafana. |
| Logs | **Loki** | ELK / OpenSearch | N'indexe que les labels, donc quelques centaines de Mo contre plusieurs Go pour Elasticsearch. Même interface Grafana, LogQL. |
| Traces | **OpenTelemetry → Tempo** | Jaeger, Zipkin | OTel est le standard neutre. Tempo est corrélé nativement aux logs Loki et génère des métriques RED. |
| Collecteur | **Grafana Alloy** | Promtail, OTel Collector | Un seul agent pour logs, OTLP et Faro. Promtail est déprécié au profit d'Alloy. |
| Expérience utilisateur | **Grafana Faro** | Sentry, Matomo | SDK web open source, Web Vitals, intégration native Grafana. |
| Charge | **k6** | JMeter | Scripts JS versionnés, seuils = SLO dans le code, export Prometheus natif, beaucoup plus léger que JMeter. |
| Alerting | **Alertmanager** | Grafana Alerting | Règles et routage versionnés en YAML, inhibition, regroupement, silences. |
| Notifications | **Discord** (webhook) + e-mail | Slack, Telegram | Gratuit, immédiat, sans compte payant. Telegram est équivalent. |
| Sécurité en exécution | **Falco** (option) | — | Détecte un shell ouvert dans un conteneur. Dépend du noyau de l'hôte (VM Ubuntu), donc optionnel. |

---

## 12. Scénarios de validation

| # | Scénario | Résultat attendu | Cahier |
|---|---|---|---|
| S1 | Injection SQL ajoutée dans `mail_notes` → commit → PR | Semgrep détecte et classe (haute), commentaire sur la PR, **merge bloqué** | ✔ |
| S2 | Déploiement en environnement de test + ZAP | Rapport ZAP, constats importés dans DefectDojo | ✔ |
| S3 | Tir k6 (charge puis pic) sur la prod de test | CPU, RAM et temps de réponse visibles dans Grafana, seuils k6 évalués | ✔ |
| S4 | Mot de passe en dur commité | Gitleaks bloque (pre-commit puis CI) | EXT |
| S5 | Dépendance Composer vulnérable | Trivy la signale ; bloquée si un correctif existe, sinon acceptation de risque | EXT |
| S6 | XSS stockée dans une note | Semgrep et/ou ZAP la détectent ; le WAF bloque la charge utile en exécution | EXT |
| S7 | Attaque par force brute sur la connexion | Alerte `ForceBruteSuspectee` sur Discord, visible dans le tableau de bord Sécurité | EXT |
| S8 | Régression de latence introduite volontairement | Vérification post-déploiement → **rollback automatique** + annotation | EXT |
| S9 | Arrêt brutal de Roundcube | `WebmailIndisponible` → notification → résolution automatique au redémarrage | EXT |
| S10 | Shell ouvert dans un conteneur | Alerte Falco (si disponible) | EXT |

---

## 13. Arborescence du dépôt (cible)

```
webmail-devsecops/
├── .github/
│   ├── workflows/          devsecops.yml · nightly.yml · load-test.yml
│   ├── dependabot.yml
│   └── pull_request_template.md
├── app/
│   ├── Dockerfile          Roundcube php-fpm + extension OpenTelemetry
│   ├── config/             config.inc.php (sans secrets)
│   └── plugins/
│       ├── mail_notes/     plugin métier, cible des démos de vulnérabilités
│       └── observability/  spans OTel + injection du SDK Faro
├── deploy/
│   ├── compose.app.yml · compose.observability.yml · compose.security.yml
│   ├── nginx/              conf + exclusions ModSecurity/CRS
│   └── mailserver/
├── observability/
│   ├── prometheus/         prometheus.yml · rules/
│   ├── alertmanager/ · loki/ · tempo/ · alloy/
│   └── grafana/provisioning/   datasources/ · dashboards/
├── security/
│   ├── semgrep/            règles maison
│   ├── policy/             Rego + seuils
│   ├── zap/                plan Automation Framework
│   ├── exceptions.yaml
│   └── gitleaks.toml
├── tests/                  unit/ (PHPUnit) · smoke/ · k6/
├── scripts/                normalisation des constats, push des métriques, rollback, création des comptes
├── docs/                   architecture.md · …
├── .pre-commit-config.yaml
├── ROADMAP.md
└── README.md
```

---

## 14. Risques et limites

| Risque | Atténuation |
|---|---|
| RAM du poste (14 Go) | Profils Compose, analyses lourdes dans le cloud GitHub, VM limitée à 6 Go (mise en veille quand elle ne sert pas), repli sur une VM étudiante |
| Le poste doit être allumé pour déployer | Les jobs du runner attendent dans la file ; la démonstration se fait poste allumé |
| Pas d'auto-instrumentation OTel pour l'IMAP de Roundcube | Spans manuels dans le plugin `observability` ; PDO est auto-instrumenté |
| Faux positifs ModSecurity sur le contenu des e-mails | Démarrage en `DetectionOnly`, exclusions ciblées, puis blocage |
| Falco dépendant du noyau de l'hôte | Composant optionnel (plus simple dans la VM Ubuntu que sous WSL2, non testé), remplaçable par l'audit Docker dans Loki |
| Runner auto-hébergé sur dépôt public | Voir §10 : déclencheurs restreints, approbation des contributeurs externes |
