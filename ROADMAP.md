# Feuille de route — construction bloc par bloc

> Fichier de suivi : mis à jour à la fin de chaque séance de travail.
> Architecture de référence : [docs/architecture.md](docs/architecture.md)

## État actuel

- **Dernière mise à jour :** 2026-12-04
- **Bloc en cours :** tout est écrit, déployé et vérifié ; **livrables produits** (rapport, présentation, vidéo : dossier Livrables du Bureau). Restent à faire par l'auteur : créer les 3 webhooks Discord (`scripts/set-discord-webhooks.sh`), répéter la démonstration en direct, relire le rapport
- **Ensuite :** soutenance. Dépôt public : https://github.com/omranedg/webmail-devsecops. La Dependabot PR n°14 (mises à jour mineures de la supervision) est laissée ouverte exprès jusqu'après la soutenance
- **Copies du dépôt :** édition dans WSL (`~/webmail-devsecops`, `gh` connecté) → GitHub (référence, CI) → exécution dans la VM VMware `webmail` (`~/webmail-devsecops`, mise à jour par `git pull`, aucun identifiant GitHub dans la VM). Les secrets et certificats, hors git, existent dans WSL et dans la VM.
- **La stack tourne dans la VM `webmail`** (plus dans WSL depuis le 2026-12-03) : les 18 services démarrent, les 16 cibles Prometheus sont `UP`, `scripts/smoke-webmail.sh` passe de bout en bout, PHPUnit 22/22, traces dans Tempo reliées aux logs Loki, RUM Faro dans Loki. Windows y accède par un tunnel SSH (lanceurs du dossier projet sur le Bureau).

## Décisions prises

| Sujet | Décision |
|---|---|
| Application cible | Roundcube (image officielle) + plugin maison `mail_notes` + docker-mailserver + PostgreSQL |
| CI/CD | GitHub Actions, dépôt **public**, runners hébergés pour les scans, runner auto-hébergé pour le déploiement |
| Exécution locale | VM VMware `webmail` : Ubuntu 26.04, Docker Engine 29.1 (store d'images containerd), 6 Go, 4 vCPU, disque de données de 40 Go pour Docker. Ports sur le 127.0.0.1 de la VM, tunnel SSH depuis Windows, pare-feu : SSH depuis le poste uniquement. WSL2 reste le poste d'édition |
| Observabilité | Prometheus · Loki · Tempo · Alloy · Grafana · Alertmanager · Faro |
| Sécurité | Gitleaks · Semgrep · Trivy · Hadolint · ZAP · Conftest · Cosign · DefectDojo · ModSecurity/CRS |
| Langue des livrables | Français |

## À confirmer

- [ ] Taille de l'équipe, et qui prend quel bloc
- [ ] Date de rendu / soutenance
- [x] Compte GitHub : `omranedg` (dépôt `omranedg/webmail-devsecops`)
- [ ] Canal de notification : Discord (par défaut) ou Telegram ; l'e-mail à `admin@lab.local` fonctionne déjà

---

## Blocs

Ordre de construction : on monte d'abord l'application (il faut quelque chose à scanner et à superviser), puis la chaîne, puis la supervision.

### Bloc 0 — Poste de travail ⏳
- [x] Git pour Windows (2.56.1)
- [x] Paquet WSL + fonctionnalités VirtualMachinePlatform et WSL activées
- [x] Redémarrage de Windows, puis `wsl --install -d Ubuntu-24.04` (Ubuntu 24.04.5, systemd actif, utilisateur `omran` par défaut)
- [x] Docker Engine 29.10 + Compose v5.8 dans Ubuntu (dépôt apt officiel), `.wslconfig` : `memory=8GB`, `processors=6`, `swap=2GB` — `hello-world` OK
- [x] Dépôt GitHub public + protection de `main` (PR obligatoire, historique linéaire, ni force-push ni suppression ; checks requis ajoutés au bloc 2). Secret scanning + push protection + alertes Dependabot activés
- [x] VM `webmail` (copie d'une VM Ubuntu 26.04 existante + disque de données de 40 Go) : Docker depuis l'archive Ubuntu, données sur `/srv/docker-data`, `ufw` (SSH depuis le poste uniquement). Stack déplacée de WSL sans rien retélécharger (images par `docker save`/`load`, dépôt par `git bundle`, secrets par `scp`)
- [x] Runner auto-hébergé `webmail-vm` (dans la VM, utilisateur `ghrunner` non administrateur, en ligne sur GitHub) : `scripts/vm/install-runner.sh` puis `register-runner.sh`

**Terminé quand :** la stack tourne dans la VM `webmail` et un workflow de test tourne sur les deux types de runner.

### Bloc 1 — Application cible ✅
- [x] `compose.app.yml` : Nginx + ModSecurity/CRS 4.25 LTS, Roundcube 1.7.5 non-root, PostgreSQL 17, docker-mailserver 16 (images épinglées par digest)
- [x] TLS local (`scripts/gen-certs.sh`), secrets (`scripts/gen-secrets.sh`), comptes de test (`scripts/seed-mail-users.sh`)
- [x] Plugin `mail_notes` (requêtes paramétrées, sortie échappée, entrées validées) + 13 tests PHPUnit
- [x] Durcissement : non-root, `no-new-privileges`, limites mémoire/CPU, réseau `backend` interne, relais Internet coupé dans Postfix
- [x] Premier `up` (18 services). Correction : racine Nginx sur `public_html/` (Roundcube ≥ 1.6, ressources via `static.php`), 404 sur les chemins inconnus
- [x] PHPUnit 13/13 dans un conteneur `composer:2` (`composer.lock` ajouté)
- [x] `scripts/smoke-webmail.sh` : alice → bob via Roundcube, note enregistrée puis relue échappée
- [x] Accès depuis le navigateur Windows : `webmail.lab.local` dans le fichier hosts + `ca.crt` dans les racines de confiance de la machine

**Terminé quand :** deux utilisateurs de test s'envoient un e-mail et y attachent une note via `https://webmail.lab.local`.

### Bloc 2 — CI sécurité ✅
- [x] Jobs : PHPUnit, Gitleaks, Semgrep (+ règles maison), Trivy fs/config, Hadolint (images Docker épinglées par digest, actions par SHA)
- [x] Build de l'image + scan Trivy + SBOM CycloneDX (`apk upgrade` dans l'image : 86 CVE Alpine → 0)
- [x] Normalisation des constats + politique Conftest (12 tests) + `exceptions.yaml` + CISA KEV — validé en local : bloque l'ancienne image, accepte la nouvelle
- [x] Premier passage sur GitHub (PR #2) : les 7 jobs verts au push et sur la PR, commentaire `security-gate` publié automatiquement sur la PR, SARIF des 6 analyses (Gitleaks, Semgrep, Trivy fs/config/image, Hadolint) dans l'onglet Security
  - 3 constats `low`, non bloquants, dans `app/Dockerfile` : DS-0026 (pas de `HEALTHCHECK`) et DL3066 ×2 (utilisateur non numérique)
  - anomalie côté GitHub : l'analyse `trivy-config` de la PR affiche « Unknown Error » (0 résultat) alors que l'envoi a réussi ; sur la branche, la même analyse montre bien son constat, et `security-gate` le compte depuis ses propres rapports
- [x] Pre-commit (Gitleaks, Semgrep, hygiène) installé dans WSL ; Dependabot ; modèle de PR
- [x] `security-gate` en check obligatoire sur `main` : seul check requis, réservé à GitHub Actions, et il échoue dès qu'un des 6 jobs n'est pas vert. Les administrateurs du dépôt peuvent encore passer outre (`enforce_admins` désactivé)
- [x] Démonstration S1 : branche `demo/s1-sqli`, `security-gate` en échec sur la PR (Semgrep, injection SQL haute), merge bloqué ; rejouable par `scripts/demo/s1-injection-sql.sh`

**Terminé quand :** une PR contenant une SQLi volontaire est bloquée avec un rapport lisible (scénario S1).

### Bloc 3 — CD & DAST ✅ vert sur `main`, déployé sur la VM
- [x] Push GHCR (`sha-<commit>`) + signature Cosign *keyless* + SBOM attesté + provenance SLSA, tag `main` posé après la décision : réussi au premier passage sur `main` (commit `bb77957`)
- [x] Environnement éphémère sur chaque PR et sur `main` : smoke test, ZAP baseline, k6 smoke, résultats dans `security-gate`
- [x] Politique Compose (Conftest, CMP-001 à CMP-009, 12 tests) dans le job IaC ; images de l'observabilité épinglées par digest
- [x] Déploiement sur la prod de test (runner auto-hébergé) avec `cosign verify` : deux déploiements réels réussis (142 s puis 91 s, 0 rollback, WAF imposé en blocage). Le retour arrière sur échec de SLO est vérifié en répétition locale (S8 : p95 1,23 s > 0,8 s, image précédente rétablie), pas encore sur la VM
- [x] ZAP complet authentifié (Automation Framework, `dast-full.yml` réutilisable) sur un environnement éphémère avec le digest signé → gate 3 → rollback si bloquant. Premier résultat sur `main` : gate verte, aucun constat haut ; 2 moyens (en-tête CSP absent, anti-clickjacking sur une page statique), 1 bas, 6 informatifs ; connexion ZAP confirmée (« Authentication Request Identified »)
- [x] Smoke tests + k6 contre le SLO (p95 < 800 ms) après déploiement, rollback automatique, annotations Grafana, métriques DORA
- [x] Workflows annexes : re-scan nocturne de l'image déployée (+ KEV, ticket si bloquant), `load-test.yml`, OpenSSF Scorecard

**Terminé quand :** un merge sur `main` déploie automatiquement et produit un rapport ZAP (scénario S2).

### Bloc 4 — Collecte (métriques, logs, traces, RUM) ✅
Voir `observability/README.md` pour la liste des points à vérifier au premier démarrage.
- [x] Prometheus + node_exporter + cAdvisor + exporters middleware + blackbox + Pushgateway (16 cibles `UP`)
- [x] Alloy → Loki (logs Docker des 17 services, labels `status_class`, `rc_task`, `rc_action`)
- [x] Plugin `observability` : OpenTelemetry → Tempo, SDK Faro 2.15.0 (servi localement)
  - extension PECL `opentelemetry` 1.5.0 + SDK dans `/opt/otel` (`app/otel/`), étape de build séparée
  - `trace_id` = `$request_id` de Nginx : chaque ligne d'accès pointe vers la trace PHP de la même requête
  - spans : racine `<MÉTHODE> <tâche>/<action>`, `roundcube.login`, `roundcube.send`, requêtes PDO
  - **valeurs SQL masquées** avant export (`SqlSanitizer`, 9 tests) : les données de session et les notes ne partent pas dans Tempo
- [x] Grafana : sources de données provisionnées (Prometheus, Loki ↔ Tempo, Alertmanager)

**Terminé quand :** toutes les cibles Prometheus sont `UP`, et on navigue d'un log vers sa trace dans Grafana.

### Bloc 5 — Visualisation & alerting ⏳ Discord à brancher
- [x] 8 tableaux de bord provisionnés en code (à relire visuellement)
- [x] Règles Prometheus (41, toutes saines : 21 alertes + 20 règles d'enregistrement) et 6 alertes Loki + routage Alertmanager
  - S9 rejoué : Roundcube arrêté → `WebmailIndisponible` en attente puis déclenchée (~2 min 30) → e-mail à `admin@lab.local` → résolution au redémarrage
  - correction : secrets d'Alertmanager montés fichier par fichier (dossier en 0700 illisible pour `nobody`)
- [ ] Notifications Discord : `scripts/set-discord-webhooks.sh` (saisie masquée des 3 URL, rechargement, alerte de test par canal) — URL à créer par l'auteur. L'e-mail à `admin@lab.local` est vérifié de bout en bout (alerte de test reçue après réparation des secrets du runner)
- [x] SLO + burn rate, règles d'anomalie (score z) — `SLOBurnRateRapide` s'est déclenchée après la panne S9, comme prévu
- [x] Annotations de déploiement, de rollback et de tir k6 sur 6 tableaux de bord ; tableau de bord **DORA** (`Livraison/09-dora.json`)

**Terminé quand :** une panne provoquée déclenche une notification puis se résout (scénario S9).

### Bloc 6 — Gestion des vulnérabilités & sécurité en exécution ✅ (vérifié dans WSL, à rejouer sur la VM)
- [x] DefectDojo 3.5 (profil `vuln`, `deploy/compose.vuln.yml`) + `scripts/defectdojo-import.sh` : 7 rapports de la démo S1 importés (16 constats actifs), ré-import idempotent
- [x] Métriques `appsec_findings` par étape (gate1, gate3, nightly) + tableau de bord Sécurité
- [x] Détection de force brute : S7 vérifié dans WSL (60 échecs en parallèle → `ForceBruteSuspectee` en 20 s, « 17 échecs en 1 min depuis 172.18.0.1 ») ; re-scan nocturne écrit (`nightly.yml`), premier passage à venir sur `main`
- [x] WAF en blocage (`MODSEC_RULE_ENGINE=On`) sur la prod de test : smoke test et k6 sans faux positif, charge XSS refusée (403)
- [x] Falco (profil `runtime`, sonde eBPF moderne, 3 capacités, sans réseau) + règles Loki `ShellDansConteneur` et `FalcoAlerteCritique` : S10 vérifié dans WSL (shell détecté, alerte en moins de 90 s, bon conteneur nommé). À confirmer sur la VM : sous WSL, Falco a cessé d'émettre une fois sans cause trouvée jusqu'à son redémarrage ; le script S10 le détecte et relance la sonde

**Terminé quand :** les scénarios S5 et S7 sont démontrables.

### Bloc 7 — Charge & scénarios de démonstration
- [x] Scénarios k6 : smoke, charge, stress, pic, endurance, parcours utilisateur (métriques dans Prometheus, seuil `P95_MAX`)
- [x] Workflow `load-test.yml`
- [x] Scripts de démonstration S1 → S10 (`scripts/demo/`, guide `docs/demonstrations.md`)
- [x] Captures : webmail (clair, sombre, mobile), 9 tableaux Grafana, Alertmanager, DefectDojo, pages GitHub (S1, exécution de main) ; elles viennent de la pile de développement (WSL) et de GitHub

**Terminé quand :** le scénario S3 complet est rejouable en une commande.

### Bloc 8 — Documentation & soutenance
- [x] Modèle de menaces STRIDE (`docs/modele-menaces.md`), `SECURITY.md` (vérification des signatures), badges du README
- [x] Rapport : architecture, choix, configurations, résultats (Word + PDF, 29 pages)
- [x] Support de présentation (18 diapositives, notes de l'orateur, plan de démonstration) et vidéo de démonstration (2 min 10)
- [ ] Répétition de la démonstration en direct (`docs/demonstrations.md`, S7 : garder les 60 tentatives par défaut, en dessous l'alerte ne se déclenche pas)

---

## Journal

| Date | Séance |
|---|---|
| 2026-11-30 | Lecture du cahier des charges, choix de Roundcube, architecture v1 (`docs/architecture.md`), feuille de route |
| 2026-11-30 | Git + WSL installés. Contrat d'interfaces. Bloc 1 écrit (stack app + plugin + tests). Blocs 4-5 écrits en parallèle par une seconde session. Corrections : ports non-root du WAF, sous-réseau fixe pour les métriques, mot de passe de l'exporter Postgres passé en secret. |
| 2026-11-30 | Après redémarrage : Ubuntu 24.04 installé dans WSL2, Docker Engine + Compose installés, `docker run hello-world` OK. `.wslconfig` passé de 5 Go/2 CPU à 8 Go/6 CPU (ancienne version : `~/.wslconfig.bak-2026-11-23`). |
| 2026-11-30 | Dépôt git initialisé (branche `main`, identité locale au dépôt avec l'adresse no-reply GitHub). Scan Gitleaks : aucune fuite. Premier commit (67 fichiers, fins de ligne LF). GitHub CLI 2.106 installé. |
| 2026-11-30 | Dépôt déplacé dans WSL (`~/webmail-devsecops`). Secrets + certificats générés, premier démarrage : 18 services, cibles Prometheus toutes `UP`. Corrections : racine Nginx `public_html/`, comptes de messagerie créés. PHPUnit 13/13. Nouveau `scripts/smoke-webmail.sh` (critère du bloc 1 vérifié en ligne de commande). |
| 2026-11-30 | Connexion `gh` dans Ubuntu, dépôt public créé et poussé, `main` protégée. Fichier hosts + CA importée côté Windows : connexion d'alice dans le navigateur OK. Bloc 1 terminé. |
| 2026-11-30 | Bloc 4 terminé : plugin `observability` (OpenTelemetry → Tempo, Faro → Loki), corrélation log ↔ trace par `$request_id`, masquage des valeurs SQL dans les spans. Bloc 5 : panne S9 rejouée, alerte reçue par e-mail après correction du montage des secrets d'Alertmanager. Smoke test : attente de la page de connexion après déploiement. PHPUnit 22/22. |
| 2026-11-30 | Bloc 2 écrit et validé en local (pipeline, security-gate Rego, règles Semgrep Roundcube, pre-commit, Dependabot). Push en attente : portée `workflow` manquante sur le jeton `gh`. Dossier projet créé sur le Bureau. Mise en pause, stack arrêtée. |
| 2026-12-03 | Stack déplacée de WSL vers une VM VMware `webmail` (Ubuntu 26.04, 6 Go, Docker 29.1 sur un disque de données de 40 Go, `ufw`). Seuls les paquets Docker ont été téléchargés : les 18 images viennent de WSL (`docker save`, 1,2 Go), démarrage en `--pull never`. Piège : avec le store containerd, les images épinglées `nom:tag@sha256:…` ressortent de `docker save` sans nom ; il faut les retaguer (`docker tag sha256:<digest> nom:tag`). Le serveur de mail attend la création des comptes (~90 s) avant de lancer Dovecot. Smoke test OK, 16 cibles `UP`. Lanceurs Windows réécrits (VM + tunnel SSH). |
| 2026-12-04 | Portée `workflow` ajoutée au jeton `gh`. Bloc 2 poussé, PR #2 ouverte vers `main` : 7 jobs verts au push et sur la PR, commentaire `security-gate` publié (3 constats `low` dans le Dockerfile), SARIF des 6 analyses dans l'onglet Security (anomalie GitHub « Unknown Error » sur `trivy-config` de la PR). VM synchronisée depuis GitHub par `git pull`. `security-gate` rendu obligatoire sur `main` (autres règles de protection inchangées). |
| 2026-12-04 | PR #2 fusionnée, démo S1 vérifiée (merge bloqué). Bloc 3 écrit et vert en CI (PR #6) : environnement éphémère, signature, SBOM, SLSA, ZAP complet, déploiement et rollback scriptés. Trouvaille : sans collecteur, chaque page attendait le délai d'export OTLP ; réponse envoyée avant l'export (`fastcgi_finish_request`) : page de connexion 500 → 28 ms, p95 k6 711 → 90 ms. Blocs 5, 6, 7 : DefectDojo, Falco, WAF en blocage, DORA, scripts S1 → S10. La VM a planté (erreur graphique VMware) : tests faits dans WSL. |
| 2026-12-04 | PR #6 fusionnée. Premier passage sur `main` : signature Cosign, attestations SBOM et SLSA, ZAP complet authentifié (gate 3 verte) ; déploiement ignoré faute de runner. Vérifiés dans WSL : S6 (403 du WAF), S7 (`ForceBruteSuspectee` en 20 s avec 6 workers en parallèle), S10 (Falco, bon conteneur nommé après correction du label), DefectDojo. |
| 2026-12-05 | Runner `webmail-vm` enregistré et en ligne. Premiers déploiements réels sur la VM (signature vérifiée, smoke test, k6 contre le SLO). Habillage du webmail (plugin `lab_theme`, français par défaut). Découvertes : cAdvisor 0.49.1 ne voit aucun conteneur avec Docker 29 (API 1.41 refusée) → 0.61.1 ; pénalité d'authentification de Dovecot partagée par tous les utilisateurs (limite documentée) ; WAF resté en détection seule sur la VM → imposé par `deploy.sh`. Scénarios S4, S5 (PR bloquées) et S8 (répétition locale) rejoués. |
| 2026-12-05 | Fin de projet : correctifs trouvés en vérifiant sur la VM (cAdvisor/Docker 29, secrets du runner devenus des répertoires, périmètre de Gitleaks, WAF imposé au déploiement), S4/S5/S8 rejoués, rapport, présentation et vidéo produits. Quatre déploiements réels, zéro retour arrière. Le lanceur « Demarrer la stack » ne recrée plus les conteneurs (il écraserait l'image signée). |
