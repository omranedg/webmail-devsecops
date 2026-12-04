#!/usr/bin/env bash
# Tir k6 contre la prod de test, depuis la VM webmail (job prod-test de load-test.yml, ou à la main) :
#
#   SCENARIO=load  scripts/load/run-k6.sh            # 20 utilisateurs, 5 min de palier
#   SCENARIO=spike DURATION=2m scripts/load/run-k6.sh
#
# Métriques k6 → Prometheus (remote write) : tableau de bord « Tests de charge k6 », à côté du CPU, de
# la RAM et des temps de réponse du webmail (scénario S3). Annotations Grafana au début et à la fin du
# tir (tag "k6"), résumé JSON dans reports/. Code de sortie 99 si un seuil k6 n'est pas tenu.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/deploy/lib.sh
source "$here/deploy/lib.sh"

scenario="${SCENARIO:-load}"
testid="$scenario-$(date +%Y%m%d-%H%M)"
export K6_SUMMARY_DIR="${K6_SUMMARY_DIR:-$PWD/reports}"

log "k6 $scenario (${DURATION:-durée par défaut du profil}) → https://webmail.lab.local, test $testid"
annotate "k6 $scenario : début du tir ($testid)" k6 load-test
set +e
k6_run "$scenario" "$testid"
rc=$?
set -e
verdict=$([ "$rc" -eq 0 ] && echo "seuils tenus" || echo "seuils NON tenus (code $rc)")
annotate "k6 $scenario : fin du tir, $verdict" k6 load-test
log "$verdict — résumé : $K6_SUMMARY_DIR/k6-$scenario.json"
exit "$rc"
