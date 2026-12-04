# Webmail DevSecOps & Observabilité

[![devsecops](https://github.com/omranedg/webmail-devsecops/actions/workflows/devsecops.yml/badge.svg?branch=main)](https://github.com/omranedg/webmail-devsecops/actions/workflows/devsecops.yml)
[![rescan nocturne](https://github.com/omranedg/webmail-devsecops/actions/workflows/nightly.yml/badge.svg)](https://github.com/omranedg/webmail-devsecops/actions/workflows/nightly.yml)
[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/omranedg/webmail-devsecops/badge)](https://scorecard.dev/viewer/?uri=github.com/omranedg/webmail-devsecops)

Projet des matières *Application Security* et *Monitoring de l'expérience et supervision des performances* :
un webmail Roundcube sécurisé par une chaîne CI/CD automatisée (SAST, SCA, secrets, DAST, politique de blocage)
et supervisé en continu (métriques, logs, traces, expérience utilisateur, alerting), dans une seule architecture.

- Architecture : [docs/architecture.md](docs/architecture.md)
- Contrat entre la stack applicative et la supervision : [docs/contrat-interfaces.md](docs/contrat-interfaces.md)
- Avancement bloc par bloc : [ROADMAP.md](ROADMAP.md)
- Supervision : [observability/README.md](observability/README.md)
- Scénarios de démonstration S1 → S10 : [docs/demonstrations.md](docs/demonstrations.md)
- Modèle de menaces (STRIDE) : [docs/modele-menaces.md](docs/modele-menaces.md) · politique de sécurité : [SECURITY.md](SECURITY.md)

## Démarrage local (Linux + Docker Engine)

Sur le poste du projet, la stack tourne dans une VM VMware Ubuntu (`webmail`). Ses ports restent sur le
127.0.0.1 de la VM et Windows y accède par un tunnel SSH, si bien que l'entrée hosts ci-dessous reste `127.0.0.1` :
`ssh -N -L 443:127.0.0.1:443 -L 3000:127.0.0.1:3000 -L 9090:127.0.0.1:9090 -L 9093:127.0.0.1:9093 <utilisateur>@<ip-de-la-vm>`.

```bash
cp deploy/.env.example deploy/.env
cp observability/.env.example observability/.env
scripts/gen-secrets.sh          # secrets aléatoires dans deploy/secrets/ et observability/secrets/
scripts/gen-certs.sh            # CA du labo + certificats webmail.lab.local et mail.lab.local
scripts/compose.sh up -d --build
scripts/seed-mail-users.sh      # comptes alice, bob, admin, zap, k6, alertmanager @lab.local
```

Côté Windows, une seule fois :
- ajouter `127.0.0.1 webmail.lab.local` dans `C:\Windows\System32\drivers\etc\hosts` ;
- importer `deploy/certs/ca.crt` dans les autorités de certification racines de confiance.

Puis ouvrir https://webmail.lab.local (identifiant `alice`, mot de passe dans `deploy/secrets/mail_alice_password.txt`)
et Grafana sur http://localhost:3000.

## Tests du plugin

```bash
docker run --rm -v "$PWD":/app -w /app composer:2 sh -c "composer install --no-interaction && vendor/bin/phpunit"
```

## Arborescence

| Dossier | Contenu |
|---|---|
| `app/` | Image Roundcube du projet et plugin `mail_notes` |
| `deploy/` | Fichiers Compose, Nginx/ModSecurity, messagerie, PostgreSQL |
| `observability/` | Prometheus, Alertmanager, Loki, Tempo, Alloy, Grafana |
| `scripts/` | Secrets, certificats, comptes de test, lanceur Compose |
| `tests/` | Tests unitaires PHPUnit |
| `docs/` | Architecture et contrat d'interfaces |
