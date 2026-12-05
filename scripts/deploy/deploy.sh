#!/usr/bin/env bash
# Déploiement de la prod de test (job "deploy" de devsecops.yml, runner auto-hébergé de la VM webmail).
#
#   1. vérification : l'image doit être signée (Cosign sans clé) par le workflow de main de ce dépôt
#      et porter une attestation SBOM ; sinon arrêt, sans avoir rien touché ;
#   2. bascule : copie de déploiement placée sur le commit, ROUNDCUBE_IMAGE et APP_VERSION écrits dans
#      deploy/.env, pile mise à jour par Docker Compose (seuls les services modifiés redémarrent) ;
#   3. contrôle : smoke test fonctionnel, puis k6 (parcours complet, seuils de latence et d'erreurs) ;
#      une régression de latence (scénario S8) fait échouer ce contrôle ;
#   4. échec → rollback.sh (commit et image précédents) ; succès → deploy_info et métriques DORA
#      dans la Pushgateway, annotation "deploy" dans Grafana.
#
#   DEPLOY_DIR=/srv/webmail scripts/deploy/deploy.sh ghcr.io/omranedg/webmail-roundcube@sha256:… <commit>
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/deploy/lib.sh
source "$here/lib.sh"

image="${1:?image à déployer, par digest}"
commit="${2:?commit déployé}"
[[ "$image" == *@sha256:* ]] || die "image non référencée par digest : $image"
version="${commit:0:12}"
started=$(date +%s)
mkdir -p "$STATE_DIR"

log "1/4  vérification de la signature et de l'attestation SBOM"
docker pull --quiet "$image" > /dev/null
verify_image "$image" || die "signature ou attestation invalide : image refusée, prod de test inchangée"
log "     signée par $SIGNER"

log "2/4  bascule vers $version"
git -C "$DEPLOY_DIR" fetch --quiet origin "$commit"
printf '%s %s %s\n' "$(git -C "$DEPLOY_DIR" rev-parse HEAD)" "$(env_get ROUNDCUBE_IMAGE)" "$(env_get APP_VERSION)" \
    > "$STATE_DIR/previous"
git -C "$DEPLOY_DIR" checkout --quiet --detach "$commit"
env_set ROUNDCUBE_IMAGE "$image"
env_set APP_VERSION "$version"
# La prod de test bloque les attaques (WAF en blocage) : c'est la politique de déploiement, pas un
# réglage manuel de deploy/.env. Valeur de repli pour une démonstration : MODSEC_RULE_ENGINE=DetectionOnly.
env_set MODSEC_RULE_ENGINE "${MODSEC_RULE_ENGINE:-On}"
dc up -d --no-build --quiet-pull

log "3/4  contrôle : page de connexion, smoke test, k6 (SLO de latence : p95 < ${SLO_P95_MS:-800} ms)"
if ! { wait_for_login 180 && "$DEPLOY_DIR/scripts/smoke-webmail.sh" &&
    DURATION="${K6_DURATION:-45s}" P95_MAX="${SLO_P95_MS:-800}" k6_run smoke "deploy-$version"; }; then
    log "contrôle en échec : retour à la version précédente"
    "$here/rollback.sh" "contrôle après déploiement en échec sur $version"
    exit 1
fi

log "4/4  publication (Pushgateway, Grafana)"
now=$(date +%s)
bump success
restore=""
if [ -f "$STATE_DIR/failing_since" ]; then
    # MTTR : temps entre le premier échec (rollback) et ce retour à une version saine
    restore="deploy_time_to_restore_seconds $((now - $(cat "$STATE_DIR/failing_since")))"
    rm -f "$STATE_DIR/failing_since"
fi
push_counters
push_metrics << EOF
# TYPE deploy_info gauge
deploy_info{version="$version",commit="$commit",image="${image##*@}"} 1
# TYPE deploy_last_success_timestamp_seconds gauge
deploy_last_success_timestamp_seconds $now
# TYPE deploy_lead_time_seconds gauge
deploy_lead_time_seconds $((now - $(git -C "$DEPLOY_DIR" show -s --format=%ct "$commit")))
# TYPE deploy_duration_seconds gauge
deploy_duration_seconds $((now - started))
$restore
EOF
annotate "Déploiement $version : $(git -C "$DEPLOY_DIR" show -s --format=%s "$commit")" deploy prod-test
log "version $version en service ($((now - started)) s)"
