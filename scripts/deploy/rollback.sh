#!/usr/bin/env bash
# Retour à la version précédente de la prod de test : commit, image Roundcube et APP_VERSION
# enregistrés par deploy.sh juste avant la bascule ($DEPLOY_DIR/.deploy/previous).
#
# Appelé par deploy.sh quand le contrôle après déploiement échoue (smoke test, k6 : scénario S8),
# par le job "rollback-dast" quand la gate 3 (ZAP complet) refuse la version, ou à la main.
#
#   DEPLOY_DIR=/srv/webmail scripts/deploy/rollback.sh "<raison>"
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/deploy/lib.sh
source "$here/lib.sh"

reason="${1:-rollback manuel}"
[ -s "$STATE_DIR/previous" ] || die "aucune version précédente enregistrée ($STATE_DIR/previous)"
read -r prev_commit prev_image prev_version < "$STATE_DIR/previous"
failed_version=$(env_get APP_VERSION)

log "rollback $failed_version → $prev_version : $reason"
git -C "$DEPLOY_DIR" checkout --quiet --detach "$prev_commit"
env_set ROUNDCUBE_IMAGE "$prev_image"
env_set APP_VERSION "$prev_version"
dc up -d --no-build --quiet-pull

if wait_for_login 180 && "$DEPLOY_DIR/scripts/smoke-webmail.sh" > /dev/null; then
    log "version $prev_version rétablie, smoke test OK"
else
    echo "::error::version $prev_version rétablie mais le smoke test échoue : intervention manuelle nécessaire" >&2
fi

now=$(date +%s)
[ -f "$STATE_DIR/failing_since" ] || echo "$now" > "$STATE_DIR/failing_since"
bump rollback
push_counters
push_metrics << EOF
# TYPE deploy_last_rollback_timestamp_seconds gauge
deploy_last_rollback_timestamp_seconds $now
EOF
annotate "Rollback $failed_version → $prev_version : $reason" deploy rollback
