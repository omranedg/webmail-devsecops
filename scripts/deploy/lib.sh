# Fonctions communes aux scripts de déploiement de la prod de test (sourcé, jamais exécuté seul).
#
# Les scripts tournent sur le runner auto-hébergé de la VM webmail et agissent sur la copie de
# déploiement $DEPLOY_DIR : un clone du dépôt qui porte, hors git, deploy/.env, les secrets et les
# certificats de la VM (installée par scripts/vm/install-runner.sh).
# shellcheck shell=bash

DEPLOY_DIR="${DEPLOY_DIR:-/srv/webmail}"
REPO="${GITHUB_REPOSITORY:-omranedg/webmail-devsecops}"
# Seule identité de signature acceptée : le workflow devsecops.yml de ce dépôt, exécuté sur main
SIGNER="${SIGNER:-https://github.com/$REPO/.github/workflows/devsecops.yml@refs/heads/main}"
ISSUER=https://token.actions.githubusercontent.com
COSIGN_IMAGE="${COSIGN_IMAGE:-ghcr.io/sigstore/cosign/cosign@sha256:7d08ec40d6f6fd9ced81a498c367ee6d4dd90d73218f58a791f78661bdbef769}" # v3.1.6
K6_IMAGE="${K6_IMAGE:-grafana/k6@sha256:d41bb79cd8de5a7ad619b53570e3712633e8bff0937010a5c6c57a4747e7a276}" # 2.4.0
PUSHGATEWAY="${PUSHGATEWAY:-http://127.0.0.1:9091}"
PROMETHEUS="${PROMETHEUS:-http://127.0.0.1:9090}"
GRAFANA="${GRAFANA:-http://127.0.0.1:3000}"
STATE_DIR="$DEPLOY_DIR/.deploy" # historique des déploiements (ignoré par git)
WEBMAIL_RESOLVE="webmail.lab.local:443:127.0.0.1"

log() { printf '%s  %s\n' "$(date +%H:%M:%S)" "$*"; }
die() { echo "::error::$*" >&2; exit 1; }

# Docker Compose sur la copie de déploiement (mêmes fichiers et .env que scripts/compose.sh)
dc() { "$DEPLOY_DIR/scripts/compose.sh" "$@"; }

env_get() { sed -n "s/^$1=//p" "$DEPLOY_DIR/deploy/.env" | tail -n1; }

env_set() {
    local file="$DEPLOY_DIR/deploy/.env"
    if grep -q "^$1=" "$file"; then
        sed -i "s|^$1=.*|$1=$2|" "$file"
    else
        printf '%s=%s\n' "$1" "$2" >> "$file"
    fi
}

cosign() {
    local config="${DOCKER_CONFIG:-$HOME/.docker}"
    mkdir -p "$config"
    docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -e DOCKER_CONFIG=/docker \
        -v "$config":/docker:ro "$COSIGN_IMAGE" "$@"
}

# Signature + attestation SBOM, émises par le workflow de main de ce dépôt ; sinon : refus
verify_image() {
    cosign verify --certificate-identity "$SIGNER" --certificate-oidc-issuer "$ISSUER" "$1" > /dev/null &&
        cosign verify-attestation --type cyclonedx --certificate-identity "$SIGNER" \
            --certificate-oidc-issuer "$ISSUER" "$1" > /dev/null
}

wait_for_login() { # secondes
    local deadline=$((SECONDS + ${1:-120}))
    while ((SECONDS < deadline)); do
        if curl -fsS --max-time 5 --cacert "$DEPLOY_DIR/deploy/certs/ca.crt" --resolve "$WEBMAIL_RESOLVE" \
            https://webmail.lab.local/ 2> /dev/null | grep -q rcmloginuser; then
            return 0
        fi
        sleep 3
    done
    echo "::error::page de connexion indisponible après ${1:-120} s" >&2
    return 1
}

# Parcours complet k6 (tests/load/webmail.js) et ses seuils : p95 < 1,5 s, < 1 % d'erreurs, 99 % de
# checks réussis pour smoke/load/soak (seuils relâchés pour stress/spike). Métriques envoyées dans
# Prometheus (tableau de bord « Tests de charge k6 »). DURATION, P95_MAX et K6_SUMMARY_DIR sont facultatifs.
k6_run() { # scénario, identifiant du test
    local mounts=(-v "$DEPLOY_DIR/tests/load":/scripts:ro) out=()
    if [ -n "${K6_SUMMARY_DIR:-}" ]; then
        mkdir -p "$K6_SUMMARY_DIR" && chmod 0777 "$K6_SUMMARY_DIR"
        mounts+=(-v "$K6_SUMMARY_DIR":/reports)
        out=(--summary-export "/reports/k6-$1.json")
    fi
    K6_PASSWORD="$(cat "$DEPLOY_DIR/deploy/secrets/mail_k6_password.txt")" \
        docker run --rm --network host --add-host webmail.lab.local:127.0.0.1 "${mounts[@]}" \
        -e K6_PASSWORD -e SCENARIO="$1" -e TESTID="$2" ${DURATION:+-e DURATION="$DURATION"} ${P95_MAX:+-e P95_MAX="$P95_MAX"} \
        -e K6_PROMETHEUS_RW_SERVER_URL="$PROMETHEUS/api/v1/write" \
        -e K6_PROMETHEUS_RW_TREND_STATS="p(95),p(99),avg,max" \
        "$K6_IMAGE" run --quiet --no-usage-report -o experimental-prometheus-rw "${out[@]}" /scripts/webmail.js
}

# Métriques au format texte de Prometheus sur stdin → Pushgateway, groupe job="deploy".
# POST : seules les métriques de même nom sont remplacées, les autres restent.
push_metrics() {
    curl -fsS --max-time 10 --data-binary @- "$PUSHGATEWAY/metrics/job/deploy" > /dev/null ||
        log "Pushgateway injoignable : métriques non publiées"
}

# Compteurs cumulés (la Pushgateway garde la dernière valeur poussée : on pousse le total)
bump() { # nom
    mkdir -p "$STATE_DIR"
    echo $(($(cat "$STATE_DIR/$1" 2> /dev/null || echo 0) + 1)) > "$STATE_DIR/$1"
}

push_counters() {
    push_metrics << EOF
# TYPE deploy_runs_total counter
deploy_runs_total{result="success"} $(cat "$STATE_DIR/success" 2> /dev/null || echo 0)
deploy_runs_total{result="rollback"} $(cat "$STATE_DIR/rollback" 2> /dev/null || echo 0)
EOF
}

# Annotation native Grafana : les tableaux de bord affichent les annotations portant le tag "deploy"
annotate() { # texte tag...
    local pw_file="$DEPLOY_DIR/observability/secrets/grafana_admin_password" user body
    if [ ! -r "$pw_file" ]; then
        log "mot de passe Grafana illisible : pas d'annotation"
        return 0
    fi
    user=$(sed -n 's/^GF_ADMIN_USER=//p' "$DEPLOY_DIR/observability/.env" 2> /dev/null | tail -n1)
    body=$(python3 -c 'import json, sys; print(json.dumps({"text": sys.argv[1], "tags": sys.argv[2:]}))' "$@")
    # Grafana vient d'être recréé par le déploiement : il peut mettre une minute à répondre. On réessaie,
    # et on journalise le code HTTP plutôt que de conclure trop vite à une panne.
    # Identifiants lus sur l'entrée standard (-K -) : ils n'apparaissent pas dans la liste des processus
    local try code
    for try in 1 2 3 4 5 6; do
        code=$(curl -sS --max-time 10 -K - -H 'Content-Type: application/json' -d "$body" \
            -o /dev/null -w '%{http_code}' "$GRAFANA/api/annotations" 2>&1 \
            <<< "user = \"${user:-admin}:$(cat "$pw_file")\"") || true
        [ "$code" = 200 ] && return 0
        log "annotation Grafana : réponse « ${code:-aucune} » (essai $try/6)"
        sleep 10
    done
    log "Grafana n'a pas accepté l'annotation : tableau de bord sans repère de déploiement"
}
