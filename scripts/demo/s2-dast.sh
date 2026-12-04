#!/usr/bin/env bash
# S2 — Déploiement dans un environnement de test + ZAP complet authentifié → rapport et DefectDojo.
# Lance le workflow réutilisable dast-full.yml sur l'image signée du tag main : environnement éphémère
# avec ce digest, ZAP Automation Framework (connexion, exploration, scan actif), gate 3.
# Puis importe le rapport dans DefectDojo s'il tourne (scripts/compose.sh --profile vuln up -d).
source "$(dirname "$0")/lib.sh"

title "S2 · ZAP complet authentifié + DefectDojo"
step "Lancement de dast-full.yml sur ghcr.io/omranedg/webmail-roundcube:main"
run gh workflow run dast-full.yml -R "$REPO" --ref main
sleep 8
id=$(gh run list -R "$REPO" --workflow dast-full.yml --limit 1 --json databaseId --jq '.[0].databaseId')
info "exécution $id : https://github.com/$REPO/actions/runs/$id"
info "scan en cours (10 à 20 min)…"
gh run watch "$id" -R "$REPO" --interval 30 > /dev/null 2>&1 || true
gh run view "$id" -R "$REPO" --json conclusion --jq '"  conclusion : " + .conclusion'

step "Rapport ZAP"
out=$(mktemp -d)
run gh run download "$id" -R "$REPO" -n dast-full-reports -D "$out"
[[ -f "$out/gate3.md" ]] && sed 's/^/    /' "$out/gate3.md" | head -40
info "rapport HTML : $out/zap/zap-full.html"
pause

step "Import dans DefectDojo (déduplication, suivi, SLA)"
if curl -sf -o /dev/null http://127.0.0.1:8080/login; then
    mkdir -p "$out/reports" && cp -R "$out/zap" "$out/reports/"
    GITHUB_REF_NAME=main scripts/defectdojo-import.sh "$out/reports"
    info "DefectDojo : http://localhost:8080 → Produit « webmail-devsecops » → Engagement « CI/CD main »"
else
    info "DefectDojo arrêté : scripts/compose.sh --profile vuln up -d, puis relancer ce scénario"
fi
