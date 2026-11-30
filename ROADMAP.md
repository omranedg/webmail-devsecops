# Feuille de route — construction bloc par bloc

> Fichier de suivi : mis à jour à la fin de chaque séance de travail.
> Architecture de référence : [docs/architecture.md](docs/architecture.md)

## État actuel

- **Dernière mise à jour :** 2026-11-30
- **Bloc en cours :** vérification des Blocs 4-5 dans Grafana, puis Bloc 2 (CI sécurité)
- **Bloqué par :** rien. Dépôt public : https://github.com/omranedg/webmail-devsecops
- **Dépôt de travail :** `~/webmail-devsecops` dans Ubuntu (WSL). La copie `C:\Users\omran\webmail-devsecops` est obsolète.
- **La stack tourne** : les 18 services démarrent, toutes les cibles Prometheus sont `UP`, `scripts/smoke-webmail.sh` passe de bout en bout, PHPUnit 13/13.

## Décisions prises

| Sujet | Décision |
|---|---|
| Application cible | Roundcube (image officielle) + plugin maison `mail_notes` + docker-mailserver + PostgreSQL |
| CI/CD | GitHub Actions, dépôt **public**, runners hébergés pour les scans, runner auto-hébergé pour le déploiement |
| Exécution locale | WSL2 + Ubuntu + Docker Engine, plafond 8 Go |
| Observabilité | Prometheus · Loki · Tempo · Alloy · Grafana · Alertmanager · Faro |
| Sécurité | Gitleaks · Semgrep · Trivy · Hadolint · ZAP · Conftest · Cosign · DefectDojo · ModSecurity/CRS |
| Langue des livrables | Français |

## À confirmer

- [ ] Taille de l'équipe, et qui prend quel bloc
- [ ] Date de rendu / soutenance
- [x] Compte GitHub : `omranedg` (dépôt `omranedg/webmail-devsecops`)
- [ ] Canal de notification : Discord (par défaut) ou Telegram

---

## Blocs

Ordre de construction : on monte d'abord l'application (il faut quelque chose à scanner et à superviser), puis la chaîne, puis la supervision.

### Bloc 0 — Poste de travail ⏳
- [x] Git pour Windows (2.56.1)
- [x] Paquet WSL + fonctionnalités VirtualMachinePlatform et WSL activées
- [x] Redémarrage de Windows, puis `wsl --install -d Ubuntu-24.04` (Ubuntu 24.04.5, systemd actif, utilisateur `omran` par défaut)
- [x] Docker Engine 29.10 + Compose v5.8 dans Ubuntu (dépôt apt officiel), `.wslconfig` : `memory=8GB`, `processors=6`, `swap=2GB` — `hello-world` OK
- [x] Dépôt GitHub public + protection de `main` (PR obligatoire, historique linéaire, ni force-push ni suppression ; checks requis ajoutés au bloc 2). Secret scanning + push protection + alertes Dependabot activés
- [ ] Runner auto-hébergé (dans WSL, utilisateur non administrateur)

**Terminé quand :** `docker run hello-world` fonctionne dans WSL et un workflow de test tourne sur les deux types de runner.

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

### Bloc 2 — CI sécurité
- [ ] Jobs : PHPUnit, Gitleaks, Semgrep (+ règles maison), Trivy fs/config, Hadolint
- [ ] Build de l'image + scan Trivy + SBOM
- [ ] Normalisation des constats + politique Conftest + `exceptions.yaml`
- [ ] SARIF dans l'onglet Security, commentaire automatique sur la PR
- [ ] Pre-commit (Gitleaks, Semgrep)

**Terminé quand :** une PR contenant une SQLi volontaire est bloquée avec un rapport lisible (scénario S1).

### Bloc 3 — CD & DAST
- [ ] Push GHCR + signature Cosign
- [ ] Environnement éphémère + ZAP baseline sur PR
- [ ] Déploiement sur la prod de test (runner auto-hébergé) avec `cosign verify`
- [ ] ZAP complet authentifié (Automation Framework)
- [ ] Smoke tests + rollback

**Terminé quand :** un merge sur `main` déploie automatiquement et produit un rapport ZAP (scénario S2).

### Bloc 4 — Collecte (métriques, logs, traces, RUM) ✍️ configs écrites (session parallèle), à exécuter
Voir `observability/README.md` pour la liste des points à vérifier au premier démarrage.
- [ ] Prometheus + node_exporter + cAdvisor + exporters middleware + blackbox + Pushgateway
- [ ] Alloy → Loki (logs Docker, audit ModSecurity, logs Roundcube)
- [ ] Plugin `observability` : OpenTelemetry → Tempo, SDK Faro
- [ ] Grafana : sources de données provisionnées

**Terminé quand :** toutes les cibles Prometheus sont `UP`, et on navigue d'un log vers sa trace dans Grafana.

### Bloc 5 — Visualisation & alerting ✍️ 8 tableaux de bord et 45 règles écrits, logique d'alerte testée par promtool
- [ ] 8 tableaux de bord provisionnés en code
- [ ] Règles d'alerte Prometheus et Loki + routage Alertmanager (Discord + e-mail)
- [ ] SLO + burn rate, règles d'anomalie (score z)
- [ ] Annotations de déploiement

**Terminé quand :** une panne provoquée déclenche une notification puis se résout (scénario S9).

### Bloc 6 — Gestion des vulnérabilités & sécurité en exécution
- [ ] DefectDojo (profil `vuln`) + import automatique de tous les rapports
- [ ] Métriques `appsec_findings` + tableau de bord Sécurité
- [ ] Détection de force brute (règle Loki), re-scan nocturne
- [ ] Options : CrowdSec, Falco

**Terminé quand :** les scénarios S5 et S7 sont démontrables.

### Bloc 7 — Charge & scénarios de démonstration
- [ ] Scénarios k6 : smoke, charge, stress, pic, endurance, parcours utilisateur
- [ ] Workflow `load-test.yml`
- [ ] Scripts de démonstration S1 → S10 + captures

**Terminé quand :** le scénario S3 complet est rejouable en une commande.

### Bloc 8 — Documentation & soutenance
- [ ] Rapport : architecture, choix, configurations, résultats
- [ ] Support de présentation + répétition de la démonstration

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
