# Fonctions communes aux scénarios de démonstration S1 → S10 (sourcé, non exécutable).
# Voir docs/demonstrations.md. DEMO_AUTO=1 enchaîne les étapes sans attendre Entrée (répétition).
# shellcheck shell=bash disable=SC2034 # variables utilisées par les scripts qui sourcent ce fichier
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

REPO="${GITHUB_REPOSITORY:-omranedg/webmail-devsecops}"
WEBMAIL=https://webmail.lab.local
RESOLVE="webmail.lab.local:443:127.0.0.1"
CA="$PWD/deploy/certs/ca.crt"
ALERTMANAGER="${ALERTMANAGER:-http://127.0.0.1:9093}"
GRAFANA_URL="${GRAFANA_URL:-http://localhost:3000}" # vu depuis Windows par le tunnel SSH
COMPOSER_IMAGE=composer@sha256:5b2137f112f939a92788ceb5e55f54859d9dbf467a44037cf7760bdda949f365 # 2.11.3
TRIVY_IMAGE=aquasec/trivy@sha256:8f6bb947dbc528902e11f2f5be52f7b519f6a39d5d148f41166f2040499768fb  # 0.76.2

if [[ -t 1 ]]; then
    B=$'\e[1m' G=$'\e[32m' R=$'\e[31m' Y=$'\e[33m' D=$'\e[2m' N=$'\e[0m'
else
    B='' G='' R='' Y='' D='' N=''
fi

title() { printf '\n%s══ %s ══%s\n' "$B" "$*" "$N"; }
step() { printf '\n%s▶ %s%s\n' "$B" "$*" "$N"; }
ok() { printf '  %sOK%s     %s\n' "$G" "$N" "$*"; }
ko() { printf '  %sÉCHEC%s  %s\n' "$R" "$N" "$*"; }
info() { printf '  %s\n' "$*"; }
die() { ko "$*"; exit 1; }
pause() { [[ "${DEMO_AUTO:-0}" == 1 ]] || read -rp "  ${D}[Entrée pour continuer]${N} " _; }
run() { printf '  %s$ %s%s\n' "$Y" "$*" "$N"; "$@"; }

# --- Alertmanager --------------------------------------------------------------------------------

active_alerts() { # nom → JSON des alertes actives de ce nom
    curl -sf "$ALERTMANAGER/api/v2/alerts?active=true&silenced=false&inhibited=false" \
        --get --data-urlencode "filter=alertname=\"$1\""
}

wait_alert() { # nom, délai max en secondes : attend que l'alerte arrive dans Alertmanager
    local name=$1 timeout=${2:-300} t=0 body
    info "attente de l'alerte $name dans Alertmanager (au plus ${timeout} s)…"
    while ((t < timeout)); do
        body=$(active_alerts "$name" || echo '[]')
        if [[ "$body" != "[]" && -n "$body" ]]; then
            ok "alerte $name reçue après ${t} s, routée vers Discord :"
            python3 -c 'import json, sys
for a in json.load(sys.stdin):
    lab, ann = a["labels"], a.get("annotations", {})
    print("         [%s] %s" % (lab.get("severity", "?"), ann.get("summary", lab["alertname"])))
    if ann.get("description"):
        print("         " + ann["description"])' <<< "$body"
            return 0
        fi
        sleep 10
        t=$((t + 10))
    done
    ko "pas d'alerte $name après ${timeout} s"
    return 1
}

wait_resolved() { # nom, délai max : attend que l'alerte disparaisse d'Alertmanager
    local name=$1 timeout=${2:-300} t=0
    info "attente de la résolution de $name (au plus ${timeout} s)…"
    while ((t < timeout)); do
        [[ "$(active_alerts "$name" || echo '[]')" == "[]" ]] && { ok "$name résolue après ${t} s (message « résolu » sur Discord)"; return 0; }
        sleep 10
        t=$((t + 10))
    done
    ko "$name toujours active après ${timeout} s"
    return 1
}

# --- Scénarios « code » : branche depuis origin/main, PR brouillon, verdict de la pipeline -------

# La branche de démonstration vit dans une copie de travail jetable (git worktree) : le dépôt dans lequel
# on travaille n'est ni déplacé de branche, ni sali, et les scripts en cours d'exécution ne changent pas.
new_branch() { # préfixe de la branche
    ROOT="$PWD"
    BRANCH="demo/$1-$(date +%m%d-%H%M%S)"
    run git fetch -q origin main
    WORKTREE=$(mktemp -d -t demo-XXXXXX)
    run git worktree add -q -b "$BRANCH" "$WORKTREE" origin/main
    cd "$WORKTREE"
}

commit_with_hooks() { # message : commit normal, les hooks pre-commit doivent le refuser
    local rc=0
    printf '  %s$ git commit -m "%s"%s\n' "$Y" "$1" "$N"
    git commit -q -m "$1" || rc=$?
    if ((rc != 0)); then
        ok "commit refusé par les hooks pre-commit (code $rc) : le problème n'est même pas commité"
        return 1
    fi
    info "${Y}hooks pre-commit absents sur ce poste (pre-commit install) : commit accepté${N}"
    return 0
}

commit_bypass() { # message : le développeur contourne les hooks, la CI doit le rattraper
    run git commit -q --no-verify -m "$1"
}

push_pr() { # titre, corps
    run git push -q -u origin "$BRANCH"
    PR_URL=$(gh pr create -R "$REPO" --draft --base main --head "$BRANCH" --title "$1" --body "$2")
    ok "PR brouillon ouverte : $PR_URL"
}

watch_checks() { # attend la fin des contrôles de la PR, puis affiche le verdict
    local checks
    info "pipeline en cours (5 à 10 min)…"
    sleep 45 # GitHub met quelques secondes à enregistrer les contrôles : sans cela, « --watch » rend la main aussitôt
    gh pr checks "$PR_URL" -R "$REPO" --watch --interval 30 > /dev/null 2>&1 || true
    checks=$(gh pr checks "$PR_URL" -R "$REPO" 2>/dev/null || true)
    awk -F'\t' '{printf "    %-60s %s\n", $1, $2}' <<< "$checks"
    if grep -qE '^security-gate[[:space:]]+fail' <<< "$checks"; then
        ok "security-gate en échec : merge bloqué (protection de branche), rapport en commentaire de la PR"
    elif grep -qE '^security-gate[[:space:]]+pass' <<< "$checks"; then
        info "security-gate réussi : la PR peut être fusionnée"
    fi
}

back_to_branch() {
    cd "$ROOT"
    git worktree remove --force "$WORKTREE"
    info "nettoyage après la démonstration (la PR reste ouverte pour la montrer) :"
    info "  gh pr close $PR_URL -R $REPO --delete-branch && git branch -D $BRANCH"
}
