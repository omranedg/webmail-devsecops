#!/usr/bin/env bash
# S3 — Tir k6 (charge puis pic) sur la prod de test : CPU, RAM et temps de réponse dans Grafana,
# seuils k6 évalués. Les métriques k6 partent dans Prometheus (remote write), chaque tir est annoté.
#   scripts/demo/s3-charge.sh               # charge 2 min puis pic
#   DURATION=5m scripts/demo/s3-charge.sh   # palier de charge plus long
source "$(dirname "$0")/lib.sh"

title "S3 · Charge puis pic sur la prod de test"
info "Grafana : $GRAFANA_URL/d/webmail-k6 (k6), /d/webmail-infra (CPU, RAM), /d/webmail-app (latence)"
step "Charge nominale : 20 utilisateurs virtuels, parcours complet (seuils stricts)"
rc_load=0
SCENARIO=load DURATION="${DURATION:-2m}" scripts/load/run-k6.sh || rc_load=$?
pause
step "Pic soudain : 5 → 80 utilisateurs (seuils relâchés : on cherche la limite)"
rc_spike=0
SCENARIO=spike scripts/load/run-k6.sh || rc_spike=$?

step "Verdict des seuils k6"
((rc_load == 0)) && ok "charge : seuils respectés" || ko "charge : seuils dépassés (code $rc_load)"
((rc_spike == 0)) && ok "pic : seuils respectés" || ko "pic : seuils dépassés (code $rc_spike)"
info "résumés JSON : reports/k6-load.json, reports/k6-spike.json"
