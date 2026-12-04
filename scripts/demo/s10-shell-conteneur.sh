#!/usr/bin/env bash
# S10 — Shell ouvert dans un conteneur : Falco le voit (appels système, sonde eBPF), Loki en fait
# l'alerte ShellDansConteneur → Alertmanager → Discord #sécurité.
# Nécessite Falco : scripts/compose.sh --profile runtime up -d falco
source "$(dirname "$0")/lib.sh"

falco() { scripts/compose.sh --profile runtime "$@"; }
falco_events() { falco logs --no-log-prefix --since "$1" falco 2>/dev/null | grep -E '^\{.*Terminal shell in container' || true; }

open_shell() {
    step "Un « attaquant » (ou un administrateur pressé) ouvre un shell dans le conteneur"
    # -t : terminal attaché, comme un « docker exec -it … sh » tapé à la main (sans attendre de saisie)
    run docker exec -t webmail-roundcube-1 sh -c 'id; cat /etc/passwd > /dev/null'
    local t=0
    while ((t < 30)); do # Falco écrit l'évènement en quelques secondes
        [[ -n "$(falco_events 1m)" ]] && return 0
        sleep 3
        t=$((t + 3))
    done
    return 1
}

title "S10 · Shell interactif dans le conteneur Roundcube"
if [[ -z "$(falco ps -q falco 2>/dev/null)" ]]; then
    step "Démarrage de Falco (profil runtime)"
    run falco up -d falco
    sleep 20
fi
if ! open_shell; then
    # Observé une fois sous WSL (noyau sans tous les points de trace) : Falco cesse d'émettre jusqu'à
    # son redémarrage. On le signale et on rejoue, plutôt que de laisser la démonstration muette.
    info "${Y}Falco n'a rien signalé : redémarrage de la sonde et nouvel essai${N}"
    run falco restart falco
    sleep 20
    open_shell || die "Falco ne voit pas le shell (voir : scripts/compose.sh --profile runtime logs falco)"
fi

step "Ce que Falco a vu"
falco_events 2m | tail -1 | python3 -c 'import json, sys
for line in sys.stdin:
    e = json.loads(line)
    f = e["output_fields"]
    print("  [%s] %s dans %s (image %s)" % (e["priority"], e["rule"], f.get("container.name"), f.get("container.image.repository")))
    print("  commande : %s, utilisateur uid=%s" % (f.get("proc.cmdline"), f.get("user.uid")))'
pause
step "Alerte : Falco → Alloy → Loki (règle ShellDansConteneur) → Alertmanager → Discord"
wait_alert ShellDansConteneur 240
