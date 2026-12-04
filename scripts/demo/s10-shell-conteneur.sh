#!/usr/bin/env bash
# S10 — Shell ouvert dans un conteneur : Falco le voit (appels système, sonde eBPF), Loki en fait
# l'alerte ShellDansConteneur → Alertmanager → Discord #sécurité.
# Nécessite Falco : scripts/compose.sh --profile runtime up -d falco
source "$(dirname "$0")/lib.sh"

title "S10 · Shell interactif dans le conteneur Roundcube"
if [[ -z "$(scripts/compose.sh --profile runtime ps -q falco 2>/dev/null)" ]]; then
    step "Démarrage de Falco (profil runtime)"
    run scripts/compose.sh --profile runtime up -d falco
    sleep 20
fi
step "Un « attaquant » (ou un administrateur pressé) ouvre un shell dans le conteneur"
# -t : terminal attaché, comme un « docker exec -it … sh » tapé à la main (sans attendre de saisie)
run docker exec -t webmail-roundcube-1 sh -c 'id; cat /etc/passwd > /dev/null'
step "Ce que Falco a vu"
scripts/compose.sh --profile runtime logs --no-log-prefix --since 2m falco 2>/dev/null |
    grep -E 'Terminal shell|Critical|Warning' | tail -3 | python3 -c 'import json, sys
for line in sys.stdin:
    try:
        e = json.loads(line)
    except ValueError:
        continue
    print("  [%s] %s" % (e.get("priority"), e.get("output", "")[:160]))' || true
pause
step "Alerte : Falco → Alloy → Loki (règle ShellDansConteneur) → Alertmanager → Discord"
wait_alert ShellDansConteneur 240
