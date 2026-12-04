#!/usr/bin/env bash
# S7 — Attaque par force brute sur la connexion : alerte ForceBruteSuspectee sur Discord, visible
# dans le tableau de bord Sécurité.
#
# Deux particularités du webmail rendent l'attaque séquentielle inoffensive, et le script en tient compte :
#   - un échec de connexion prend ~18 s (délai d'authentification du serveur IMAP) : un seul client
#     n'atteint pas 10 échecs par minute, il faut des tentatives en parallèle, comme un vrai outil ;
#   - Roundcube verrouille un compte après 3 échecs par minute (login_rate_limit) : les essais suivants
#     sont refusés sans interroger IMAP, mais restent journalisés (« Failed login … error: 4 »).
# La règle Loki compte donc les échecs par IP source (> 10 par minute, pendant 1 min).
# WORKERS reste inférieur au nombre de workers PHP-FPM (8) : le webmail doit rester joignable.
source "$(dirname "$0")/lib.sh"

ATTEMPTS="${ATTEMPTS:-60}"
WORKERS="${WORKERS:-6}"
title "S7 · Force brute sur la page de connexion"
info "Grafana : $GRAFANA_URL/d/webmail-security → « Échecs de connexion par minute », « IP sources »"
step "$ATTEMPTS tentatives de connexion avec de faux mots de passe, $WORKERS en parallèle (5 comptes visés)"

users=(alice bob admin zap k6)
attempt() { # n° de la tentative
    local n=$1 user=${users[$(($1 % ${#users[@]}))]} jar token code
    jar=$(mktemp)
    token=$(curl -s --cacert "$CA" --resolve "$RESOLVE" -c "$jar" -b "$jar" "$WEBMAIL/" |
        grep -oE '"request_token":"[^"]+"' | head -1 | cut -d'"' -f4)
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 60 --cacert "$CA" --resolve "$RESOLVE" -c "$jar" -b "$jar" \
        "$WEBMAIL/?_task=login" --data-urlencode "_token=$token" -d _task=login -d _action=login \
        -d _timezone=Europe/Paris -d _url= --data-urlencode "_user=$user@lab.local" \
        --data-urlencode "_pass=essai-$RANDOM$RANDOM")
    rm -f "$jar"
    printf '  tentative %2d/%d  %-20s HTTP %s\n' "$n" "$ATTEMPTS" "$user@lab.local" "$code"
}
worker() { # n° du worker : traite les tentatives w, w+WORKERS, …
    local n
    for ((n = $1; n <= ATTEMPTS; n += WORKERS)); do attempt "$n"; done
}
for w in $(seq 1 "$WORKERS"); do worker "$w" & done
wait
ok "$ATTEMPTS échecs envoyés (journalisés par Roundcube : log_logins=true)"
pause

step "Détection : règle LogQL du ruler Loki → Alertmanager → Discord #sécurité"
wait_alert ForceBruteSuspectee 300
info "Les comptes visés restent verrouillés 1 min (login_rate_limit), puis l'alerte se résout seule."
