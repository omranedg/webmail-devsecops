#!/usr/bin/env bash
# Publication des résultats de sécurité d'un push sur main (job "publish-results", runner de la VM) :
#   - métriques appsec_* vers la Pushgateway, un groupe par étape (gate1 : pipeline, gate3 : ZAP
#     complet, nightly : rescan) → tableau de bord Sécurité et alertes NouvelleVulnCritique / GateSecuriteBloque ;
#   - import des rapports bruts dans DefectDojo (profil vuln), s'il tourne.
#
#   DEPLOY_DIR=/srv/webmail scripts/deploy/publish-results.sh <dossier des rapports>
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/deploy/lib.sh
source "$here/lib.sh"

reports="${1:?dossier des rapports}"

for file in "$reports"/metrics-*.prom; do
    [ -e "$file" ] || continue
    stage=$(basename "$file" .prom)
    stage=${stage#metrics-}
    if curl -fsS --max-time 10 --data-binary @"$file" "$PUSHGATEWAY/metrics/job/appsec/stage/$stage" > /dev/null; then
        log "métriques $stage publiées"
    else
        log "Pushgateway injoignable : métriques $stage non publiées"
    fi
done

"$DEPLOY_DIR/scripts/defectdojo-import.sh" "$reports" || log "import DefectDojo non effectué (voir ci-dessus)"
