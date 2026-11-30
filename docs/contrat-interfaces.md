# Contrat d'interfaces entre la stack applicative et la stack d'observabilité

Ce fichier fixe les noms, ports et formats partagés par `deploy/compose.app.yml` (Bloc 1–2) et `deploy/compose.observability.yml` (Blocs 3–5).
Toute modification se fait ici d'abord, puis des deux côtés.

## Projet Compose

- Nom de projet : `webmail` (`docker compose -p webmail -f deploy/compose.app.yml -f deploy/compose.observability.yml ...`)
- Profils : `app` et `obs` (toujours actifs), `vuln` (DefectDojo), `scan` (ZAP, k6)

## Réseaux

| Réseau | Déclaré dans | Membres |
|---|---|---|
| `edge` | compose.app.yml | `waf` |
| `backend` (`internal: true`) | compose.app.yml | `waf`, `roundcube`, `db`, `mailserver`, plus les exporters qui doivent lire ces services |
| `observability` | compose.observability.yml | toute la stack d'observabilité, plus `waf` et `roundcube` (OTLP, Faro) et `mailserver` (sondes IMAP/SMTP, e-mails d'Alertmanager) |

## Services applicatifs (côté app)

L'image WAF (`owasp/modsecurity-crs`, variante nginx) tourne **sans root** : elle écoute sur 8443 (TLS) et 8080 (HTTP) dans le conteneur. Seul 443→8443 est publié sur l'hôte. Le port 8080 n'est **jamais** publié.

| Service | Port interne | Exposé sur l'hôte | Point de métriques |
|---|---|---|---|
| `waf` (Nginx + ModSecurity + CRS) | 8443 (TLS), 8080 (HTTP : redirection, `/healthz`, métriques) | `443:8443` | `http://waf:8080/metrics/nginx` (stub_status ; autorisé depuis `172.16.0.0/12` uniquement, via `METRICS_ALLOW_FROM`) |
| `roundcube` (php-fpm) | 9000 (FastCGI) | non | statut FPM : `tcp://roundcube:9000/fpm-status` |
| `db` (PostgreSQL) | 5432 | non | rôle `postgres_exporter` (`pg_monitor`) créé au premier démarrage ; mot de passe = secret Compose `exporter_db_password` |
| `mailserver` (docker-mailserver) | 25, 587, 993 | non | métriques Postfix à partir des logs ; Dovecot optionnel |

Nom d'hôte public du webmail : `webmail.lab.local` (certificat local).

## Logs (stdout de chaque conteneur, collectés par Alloy via le socket Docker)

- **Nginx access log**, une ligne JSON par requête :
  `ts, remote_addr, method, uri, status, request_time, upstream_time, bytes_sent, user_agent, rc_task, rc_action, trace_id`
  (`rc_task` = `$arg__task`, `rc_action` = `$arg__action`, `trace_id` = celui du `traceparent` reçu s'il est valide, sinon `$request_id`. Ce même identifiant est transmis à PHP dans `HTTP_TRACEPARENT` : chaque ligne d'accès vers `index.php` pointe donc vers sa trace Tempo)
- **Audit ModSecurity** : JSON sur stdout (`MODSEC_AUDIT_LOG_FORMAT=JSON`, `MODSEC_AUDIT_LOG=/dev/stdout`)
- **Roundcube** : `log_driver = 'stdout'`, `log_logins = true`. Les échecs de connexion contiennent la chaîne `Failed login for` et l'IP source.
- **Mailserver** : logs Postfix/Dovecot sur stdout (comportement par défaut de docker-mailserver)
- Labels Docker utilisés pour la découverte : `com.docker.compose.project=webmail`, `com.docker.compose.service=<nom>`

## Traces et RUM

- OTLP : `http://alloy:4318` (HTTP) et `alloy:4317` (gRPC)
- Variables côté Roundcube : `OTEL_SERVICE_NAME=roundcube`, `OTEL_EXPORTER_OTLP_ENDPOINT=http://alloy:4318`, `OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf`, `OTEL_RESOURCE_ATTRIBUTES=service.version=<digest>,deployment.environment=prod-test`
- Instrumentation PHP : extension PECL `opentelemetry` + SDK dans `/opt/otel` (`app/otel/`), chargé par `auto_prepend_file`. `bootstrap.php` ouvre le span racine SERVER de chaque requête `index.php` ; le plugin `observability` le renomme `<MÉTHODE> <tâche>/<action>` et ajoute `roundcube.login` (IMAP) et `roundcube.send` (SMTP). Les requêtes SQL sont tracées par l'auto-instrumentation PDO. Aucune adresse e-mail ni aucun contenu de message dans les spans.
- Faro : SDK `@grafana/faro-web-sdk` 2.15.0 servi par le plugin (`plugins/observability/js/`, pas de CDN). Le navigateur envoie à `https://webmail.lab.local/faro/collect` (même origine). `waf` relaie vers `http://alloy:12347/collect`.

## Métriques poussées par la pipeline (Pushgateway `http://pushgateway:9091`)

| Métrique | Labels |
|---|---|
| `appsec_findings` (gauge) | `severity` (critical, high, medium, low), `scanner` (semgrep, gitleaks, trivy, zap, hadolint), `status` (active, accepted) |
| `appsec_gate_decision` (gauge 0/1) | `stage` (gate1, gate2, gate3), `decision` (pass, block) |
| `deploy_info` (gauge = 1) | `version`, `commit` |

## Charge

- k6 écrit dans Prometheus par remote write : `http://prometheus:9090/api/v1/write` (Prometheus lancé avec `--web.enable-remote-write-receiver`)

## Réseau observability et comptes partagés

- Sous-réseau fixe `172.30.10.0/24` (déclaré dans compose.observability.yml). Le WAF n'autorise `/metrics/nginx` que depuis cette plage.
- Alertmanager envoie ses e-mails avec le compte `alertmanager@lab.local` (mot de passe `observability/secrets/smtp_password`) à `admin@lab.local`. Les deux comptes sont créés par `scripts/seed-mail-users.sh`.

## Ports d'administration (hôte, liés à 127.0.0.1)

Grafana `3000` · Prometheus `9090` · Alertmanager `9093` · Alloy UI `12345` · DefectDojo `8080` (profil `vuln`)
