# Webmail DevSecOps & Observabilité

Projet des matières *Application Security* et *Monitoring de l'expérience et supervision des performances* :
un webmail Roundcube sécurisé par une chaîne CI/CD automatisée (SAST, SCA, secrets, DAST, politique de blocage)
et supervisé en continu (métriques, logs, traces, expérience utilisateur, alerting), dans une seule architecture.

- Architecture : [docs/architecture.md](docs/architecture.md)
- Contrat entre la stack applicative et la supervision : [docs/contrat-interfaces.md](docs/contrat-interfaces.md)
- Avancement bloc par bloc : [ROADMAP.md](ROADMAP.md)
- Supervision : [observability/README.md](observability/README.md)

## Démarrage local (WSL2 + Docker Engine)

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
