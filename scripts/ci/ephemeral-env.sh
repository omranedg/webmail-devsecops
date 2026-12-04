#!/usr/bin/env bash
# Environnement éphémère : la pile applicative de la prod de test (WAF, Roundcube, PostgreSQL,
# docker-mailserver), sans l'observabilité, sur un runner GitHub jetable (docs/architecture.md §5.1).
# Secrets, certificats et comptes de test sont générés à la volée et disparaissent avec le runner.
#
#   ROUNDCUBE_IMAGE=webmail/roundcube:<tag> scripts/ci/ephemeral-env.sh up
#   scripts/ci/ephemeral-env.sh logs
set -euo pipefail
cd "$(dirname "$0")/../.."

: "${ROUNDCUBE_IMAGE:?image Roundcube à démarrer (déjà chargée ou disponible dans un registre)}"
export ROUNDCUBE_IMAGE
export OTEL_TRACES_EXPORTER=none # pas d'Alloy ici : traces désactivées plutôt qu'un export voué à l'échec
compose=(docker compose -p webmail --project-directory deploy -f deploy/compose.app.yml --profile app)
RESOLVE=webmail.lab.local:443:127.0.0.1

wait_for() { # description, tentatives, commande...
    local what="$1" tries="$2"; shift 2
    for _ in $(seq 1 "$tries"); do
        if "$@" >/dev/null 2>&1; then echo "prêt     $what"; return 0; fi
        sleep 2
    done
    echo "::error::$what : indisponible après $((tries * 2)) s" >&2
    return 1
}

case "${1:-up}" in
up)
    scripts/gen-secrets.sh > /dev/null
    scripts/gen-certs.sh > /dev/null 2>&1
    "${compose[@]}" up -d --no-build --quiet-pull

    # docker-mailserver ne lance Dovecot qu'une fois un compte créé. Sur un volume neuf (runner
    # GitHub), "setup email list" échoue tant qu'il n'y a aucun compte : on attend seulement que le
    # conteneur accepte des commandes, puis chaque création est réessayée le temps qu'il démarre.
    wait_for "docker-mailserver" 60 "${compose[@]}" exec -T mailserver true
    existing=$("${compose[@]}" exec -T mailserver setup email list 2> /dev/null || true)
    for user in alice bob admin zap k6; do
        grep -q "$user@lab.local" <<< "$existing" && continue # relance : comptes déjà créés
        created=false
        for _ in $(seq 1 20); do
            if "${compose[@]}" exec -T mailserver setup email add "$user@lab.local" \
                "$(cat "deploy/secrets/mail_${user}_password.txt")" > /dev/null 2>&1; then
                created=true
                break
            fi
            sleep 3
        done
        $created || { echo "::error::compte $user@lab.local : création impossible" >&2; exit 1; }
    done
    echo "prêts    comptes alice, bob, admin, zap, k6"

    wait_for "IMAPS (993)" 90 "${compose[@]}" exec -T mailserver sh -c "ss -ltn | grep -q ':993 '"
    wait_for "page de connexion" 60 sh -c \
        "curl -fsS --cacert deploy/certs/ca.crt --resolve $RESOLVE https://webmail.lab.local/ | grep -q rcmloginuser"
    ;;
logs)
    "${compose[@]}" ps -a
    "${compose[@]}" logs --no-color --tail 150
    ;;
*)
    echo "usage : $0 up|logs" >&2
    exit 2
    ;;
esac
