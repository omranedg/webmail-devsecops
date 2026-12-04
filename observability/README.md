# Stack d'observabilité (Blocs 4 et 5)

Métriques, logs, traces et expérience utilisateur du webmail, plus le routage des alertes.
Contrat partagé avec la stack applicative : [`docs/contrat-interfaces.md`](../docs/contrat-interfaces.md).

## Composants

| Service | Image | Rôle | Réservé / limite RAM |
|---|---|---|---|
| `prometheus` | prom/prometheus:v3.4.0 | Métriques, règles, remote write (k6, Tempo) | 400 / 512 Mo |
| `alertmanager` | prom/alertmanager:v0.28.1 | Routage Discord + e-mail, inhibition | 32 / 64 Mo |
| `pushgateway` | prom/pushgateway:v1.11.0 | Métriques de la pipeline (`appsec_*`, `deploy_info`) | 24 / 48 Mo |
| `loki` | grafana/loki:3.4.2 | Logs + ruler (alertes LogQL) | 300 / 384 Mo |
| `tempo` | grafana/tempo:2.7.2 | Traces + métriques RED (span metrics, service graph) | 300 / 384 Mo |
| `alloy` | grafana/alloy:v1.8.0 | Collecte logs Docker, OTLP, Faro ; métriques `webmail_http_*` dérivées des logs Nginx | 200 / 256 Mo |
| `grafana` | grafana/grafana:11.6.0 | 8 tableaux de bord provisionnés | 200 / 256 Mo |
| `node-exporter` | prom/node-exporter:v1.9.1 | CPU, RAM, disque de l'hôte Docker (VM `webmail`) | 24 / 48 Mo |
| `cadvisor` | gcr.io/cadvisor/cadvisor:v0.49.1 | CPU, RAM, réseau par conteneur | 64 / 128 Mo |
| `blackbox` | prom/blackbox-exporter:v0.26.0 | Sondes HTTPS (connexion), IMAP 993, SMTP 587, certificats | 24 / 48 Mo |
| `nginx-exporter` | nginx/nginx-prometheus-exporter:1.4.0 | stub_status du WAF | 16 / 32 Mo |
| `phpfpm-exporter` | hipages/php-fpm_exporter:2.2.0 | Pool php-fpm de Roundcube | 16 / 32 Mo |
| `postgres-exporter` | quay.io/prometheuscommunity/postgres-exporter:v0.17.1 | Base Roundcube | 24 / 48 Mo |
| **Total** | | | **≈ 1,6 Go réservés / 2,2 Go max** |

## Démarrage

```bash
# 1. Secrets (jamais commités : voir .gitignore)
cp observability/.env.example observability/.env           # puis éditer
mkdir -p observability/secrets
printf '%s' 'motDePasseFort'           > observability/secrets/grafana_admin_password
printf '%s' 'https://discord.com/api/webhooks/…' > observability/secrets/discord_alertes_url
printf '%s' 'https://discord.com/api/webhooks/…' > observability/secrets/discord_critique_url
printf '%s' 'https://discord.com/api/webhooks/…' > observability/secrets/discord_securite_url
printf '%s' 'motDePasseSmtp'           > observability/secrets/smtp_password

# 2. Lancement (avec la stack applicative, même projet Compose)
docker compose -p webmail --env-file observability/.env \
  -f deploy/compose.app.yml -f deploy/compose.observability.yml \
  --profile app --profile obs up -d
```

Accès (liés à 127.0.0.1) : Grafana http://localhost:3000 · Prometheus http://localhost:9090 · Alertmanager http://localhost:9093 · Alloy http://localhost:12345 · Pushgateway http://localhost:9091

## Arborescence

```
observability/
├── prometheus/prometheus.yml        cibles de collecte
├── prometheus/rules/                infra · app · slo · anomalies · security
├── alertmanager/alertmanager.yml    routage, inhibition, récepteurs
├── loki/loki.yml + loki/rules/      stockage local 7 j + alertes LogQL (force brute, WAF, mail, Web Vitals)
├── tempo/tempo.yml                  traces 72 h + metrics-generator
├── alloy/config.alloy               logs Docker, parsing Nginx/ModSecurity, OTLP, Faro
├── blackbox/blackbox.yml            sondes HTTP, IMAP, SMTP
└── grafana/
    ├── provisioning/                sources de données (uid fixes) + fournisseur de tableaux de bord
    └── dashboards/                  Supervision/ (6) · Securite/ (1) · Tests de charge/ (1)
```

## D'où viennent les métriques HTTP

`nginx-exporter` ne donne ni codes de statut ni latence. Alloy lit donc l'access log JSON de Nginx et produit :

- `webmail_http_requests_total{status_class, rc_task, rc_action}`
- `webmail_http_request_duration_seconds_bucket{le, …}` (seaux 0,05 → 10 s, dont 0,8 s pour le SLO)

Elles sont exposées sur `alloy:12345/metrics` et collectées par Prometheus (job `alloy`). Les valeurs de `rc_task` / `rc_action` hors liste connue sont remplacées par `autre`, pour que les scans ZAP ne fassent pas exploser la cardinalité.

## Tableaux de bord

| Dossier | Tableau | Usage principal |
|---|---|---|
| Supervision | Vue d'ensemble | État global, SLO, alertes en cours, version déployée |
| Supervision | Infrastructure | **CPU et RAM par conteneur** (scénario du cahier), hôte Docker |
| Supervision | Performances applicatives | RED par action Roundcube, php-fpm, PostgreSQL, spans |
| Supervision | Expérience utilisateur | Web Vitals (Faro), erreurs JS, Apdex, sonde synthétique |
| Supervision | Messagerie | Sondes IMAP/SMTP, remises Postfix, connexions IMAP |
| Supervision | SLO & budget d'erreur | Disponibilité, burn rate, scores z |
| Sécurité | Sécurité | Constats de la pipeline, gates, WAF, force brute |
| Tests de charge | Tests de charge k6 | **Charge, temps de réponse, CPU, RAM** pendant un tir k6 |

## Lancer k6 pour alimenter le tableau de bord

```bash
K6_PROMETHEUS_RW_SERVER_URL=http://localhost:9090/api/v1/write \
K6_PROMETHEUS_RW_TREND_STATS="p(95),p(99),avg,max" \
k6 run -o experimental-prometheus-rw --tag testid=charge-$(date +%s) tests/k6/load.js
```

## Particularités de l'hôte

- `node-exporter` mesure la VM Ubuntu `webmail` (6 Go), pas Windows. Jusqu'au 2026-12-03 la stack tournait dans WSL2 : la RAM vue était alors le plafond de `.wslconfig` (8 Go).
- La racine `/` est montée sans `rslave` pour rester compatible avec WSL2, où la propagation partagée n'est pas garantie. Les points de montage `/mnt/wsl*` et `/usr/lib/wsl` sont exclus (sans effet dans la VM).
- `cadvisor` a besoin de `/var/lib/docker` : Docker Engine tourne directement dans la VM (pas Docker Desktop). Dans la VM, `/var/lib/docker` et `/var/lib/containerd` sont des montages du disque de données (`/srv/docker-data`).

## Points d'attention sécurité

- `alloy` monte le socket Docker (découverte et lecture des logs) et `cadvisor` tourne en mode privilégié : ces deux conteneurs ont un accès étendu au moteur Docker. Risque accepté pour le laboratoire. Amélioration possible : un proxy de socket limité aux endpoints `/containers` et `/logs`.
- `volumes-init` s'exécute une seule fois (attribution des volumes Tempo et Pushgateway à leurs utilisateurs non-root), puis s'arrête.
- Aucun port d'administration n'est publié ailleurs que sur `127.0.0.1`. Les secrets sont lus depuis `observability/secrets/` (ignoré par Git).

## Vérifier la configuration sans Docker

```bash
promtool check config --syntax-only observability/prometheus/prometheus.yml
promtool check rules observability/prometheus/rules/*.yml
promtool test rules observability/prometheus/tests/alerts.test.yml   # tests unitaires des alertes
amtool check-config observability/alertmanager/alertmanager.yml
```
