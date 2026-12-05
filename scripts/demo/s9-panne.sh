#!/usr/bin/env bash
# S9 — Arrêt brutal de Roundcube : WebmailIndisponible (sonde Blackbox de la page de connexion)
# → notification Discord #critique → résolution automatique au redémarrage.
source "$(dirname "$0")/lib.sh"

title "S9 · Panne de Roundcube"
info "Grafana : $GRAFANA_URL/d/webmail-overview et /d/webmail-slo (budget d'erreur consommé)"
step "Arrêt immédiat du conteneur Roundcube (sans délai de grâce)"
# « stop -t 0 » et non « kill » : la politique « unless-stopped » relance aussitôt un conteneur tué
# (code 137) et il n'y aurait aucune panne à détecter ; un arrêt demandé n'est pas relancé.
run scripts/compose.sh stop -t 0 roundcube
code=$(curl -s -o /dev/null -w '%{http_code}' --cacert "$CA" --resolve "$RESOLVE" "$WEBMAIL/")
info "page de connexion : HTTP $code (le WAF répond, Roundcube derrière ne répond plus)"
step "Détection : sonde en échec pendant 2 min → alerte critique"
wait_alert WebmailIndisponible 360 || true
pause
step "Redémarrage"
run scripts/compose.sh start roundcube
wait_resolved WebmailIndisponible 360 || true
