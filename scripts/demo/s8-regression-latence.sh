#!/usr/bin/env bash
# S8 — Régression de latence introduite volontairement : la vérification après déploiement mesure
# p95 > 800 ms (SLO) → rollback automatique + annotation Grafana + métriques DORA.
#
# Le correctif (scripts/demo/patches/s8-latence.patch) ajoute 1 s à chaque requête. Il passe la CI
# (k6 en CI : seuil large de 1,5 s, pas de SLO sur un runner partagé) mais pas le contrôle de la prod
# de test. Nécessite le runner auto-hébergé (variable SELF_HOSTED_RUNNER=true).
#   scripts/demo/s8-regression-latence.sh          # PR + merge (fusion manuelle de la PR)
#   scripts/demo/s8-regression-latence.sh local    # sans GitHub : image locale, même contrôle k6
source "$(dirname "$0")/lib.sh"

title "S8 · Régression de latence → rollback automatique"
info "Grafana : $GRAFANA_URL/d/webmail-app (latence, annotations « Déploiement » et « Rollback »)"

if [[ "${1:-}" == local ]]; then
    # Répétition sans GitHub ni runner : même contrôle k6 (SLO) et même annotation que la pipeline,
    # mais seule l'image Roundcube change (la copie de travail n'est pas déplacée de commit).
    export DEPLOY_DIR="$PWD"
    # shellcheck source=scripts/deploy/lib.sh
    source scripts/deploy/lib.sh
    step "Construction d'une image avec le correctif de latence"
    tmp=$(mktemp -d)
    git worktree add -q --detach "$tmp" HEAD
    git -C "$tmp" apply "$PWD/scripts/demo/patches/s8-latence.patch"
    run docker build -q -t webmail/roundcube:s8-latence "$tmp/app"
    git worktree remove --force "$tmp"

    step "« Déploiement » de l'image régressée"
    ROUNDCUBE_IMAGE=webmail/roundcube:s8-latence run scripts/compose.sh up -d --no-build roundcube
    annotate "Déploiement s8-latence (répétition locale)" deploy prod-test || true
    wait_for_login 120 || die "page de connexion indisponible"

    step "Contrôle après déploiement : k6, SLO p95 < 800 ms"
    if P95_MAX=800 DURATION=30s k6_run smoke "s8-$(date +%H%M%S)"; then
        ko "le SLO est respecté : la régression n'a pas été détectée"
    else
        ok "SLO dépassé : contrôle en échec, rollback"
    fi
    run scripts/compose.sh up -d --no-build roundcube # image de deploy/.env : version précédente
    wait_for_login 120 && ok "version précédente rétablie"
    annotate "Rollback s8-latence → version précédente : SLO de latence dépassé" deploy rollback || true
    exit 0
fi

new_branch s8-latence
step "Le développeur active un « cache » mal configuré : +1 s par requête"
run git apply scripts/demo/patches/s8-latence.patch
git --no-pager diff -U0 | grep -E '^\+ ' || true
git add -A app/plugins/mail_notes
commit_with_hooks "mail_notes : cache des notes" || commit_bypass "mail_notes : cache des notes"
push_pr "S8 · Cache des notes (démonstration régression de latence)" \
    "Scénario S8 (docs/demonstrations.md) : +1 s par requête. Attendu : CI verte, puis rollback automatique après déploiement (SLO p95 < 800 ms)."
watch_checks
pause
step "La CI passe : fusion, puis déploiement par le runner auto-hébergé"
info "fusionner la PR : gh pr merge $PR_URL -R $REPO --squash"
info "puis suivre : gh run watch -R $REPO \$(gh run list -R $REPO --branch main --limit 1 --json databaseId --jq '.[0].databaseId')"
info "attendu : job « Déploiement » en échec, « Rollback A → B » annoté, deploy_runs_total{result=\"rollback\"} + 1"
info "et ne pas oublier de revenir en arrière dans main : git revert du commit de la démonstration"
back_to_branch
