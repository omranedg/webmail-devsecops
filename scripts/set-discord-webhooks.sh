#!/usr/bin/env bash
# Enregistre les trois webhooks Discord d'Alertmanager, recharge sa configuration et envoie une
# alerte de test sur chaque canal. Les URL sont saisies sans écho (jamais dans l'historique du shell,
# jamais en argument visible dans ps) et écrites dans observability/secrets/ (ignoré par git).
#
#   scripts/set-discord-webhooks.sh          # saisie des trois URL, puis test
#   scripts/set-discord-webhooks.sh --test   # test seul, URL déjà enregistrées
#
# Discord : Paramètres du salon → Intégrations → Webhooks → Nouveau webhook → Copier l'URL.
set -euo pipefail
cd "$(dirname "$0")/.."

ALERTMANAGER="${ALERTMANAGER:-http://127.0.0.1:9093}"
pattern='^https://(discord\.com|discordapp\.com|ptb\.discord\.com|canary\.discord\.com)/api/webhooks/[0-9]{17,20}/[A-Za-z0-9_-]{60,80}$'
declare -A purpose=(
    [alertes]="avertissements (latence, erreurs, ressources)"
    [critique]="alertes critiques (indisponibilité, SLO)"
    [securite]="sécurité (force brute, WAF, Falco)"
)

if [[ "${1:-}" != --test ]]; then
    mkdir -p observability/secrets && chmod 0700 observability/secrets
    for channel in alertes critique securite; do
        while :; do
            read -rsp "URL du webhook #$channel — ${purpose[$channel]} : " url
            echo
            url="${url//[[:space:]]/}"
            [[ "$url" =~ $pattern ]] && break
            echo "  format inattendu (https://discord.com/api/webhooks/<id>/<jeton>), recommencer"
        done
        printf '%s' "$url" > "observability/secrets/discord_${channel}_url"
        chmod 0644 "observability/secrets/discord_${channel}_url" # lu par l'utilisateur nobody d'Alertmanager
        echo "  enregistré  observability/secrets/discord_${channel}_url"
    done
    unset url
    curl -sf -X POST "$ALERTMANAGER/-/reload" > /dev/null && echo "Alertmanager rechargé"
fi

# Une alerte de test par canal, résolue automatiquement après 2 minutes
ends=$(date -u -d '+2 min' +%Y-%m-%dT%H:%M:%SZ)
payload=$(python3 - "$ends" << 'PY'
import json, sys
ends = sys.argv[1]
# Noms distincts : la règle d'inhibition « critique masque l'avertissement de même nom » ne joue pas
def alert(name, labels, summary):
    return {"labels": {"alertname": name, "service": "alertmanager", **labels},
            "annotations": {"summary": summary, "description": "Alerte de test envoyée par scripts/set-discord-webhooks.sh"},
            "endsAt": ends}
print(json.dumps([
    alert("TestDiscordAlertes", {"severity": "warning"}, "Test du canal #alertes"),
    alert("TestDiscordCritique", {"severity": "critical"}, "Test du canal #critique (et e-mail admin@lab.local)"),
    alert("TestDiscordSecurite", {"severity": "warning", "category": "security"}, "Test du canal #sécurité"),
]))
PY
)
curl -sf -X POST -H 'Content-Type: application/json' -d "$payload" "$ALERTMANAGER/api/v2/alerts" > /dev/null
echo "3 alertes de test envoyées : elles arrivent sur Discord après le group_wait (30 s)"
echo "puis « RESOLVED » environ 2 min plus tard. En cas d'absence : scripts/compose.sh logs alertmanager"
