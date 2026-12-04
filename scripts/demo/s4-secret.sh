#!/usr/bin/env bash
# S4 — Mot de passe en dur commité : Gitleaks bloque (pre-commit, puis CI si le hook est contourné).
# La valeur est fabriquée à l'exécution (aléatoire, au format d'un jeton GitHub) : aucun vrai secret,
# et aucun motif détectable n'est stocké dans le dépôt.
source "$(dirname "$0")/lib.sh"

title "S4 · Secret commité par erreur"
new_branch s4-secret
step "Le développeur colle un jeton d'API dans la configuration du plugin"
fake="ghp_$(head -c 400 /dev/urandom | tr -dc 'A-Za-z0-9' | head -c 36)"
cat >> app/plugins/mail_notes/config.inc.php.dist << EOF
<?php
// Synchronisation des notes avec le service de sauvegarde
\$config['mail_notes_backup_token'] = '$fake';
EOF
run git --no-pager diff --stat
info "jeton factice : ${fake:0:8}… (36 caractères aléatoires)"
pause

step "Commit : le hook Gitleaks refuse le secret"
git add app/plugins/mail_notes/config.inc.php.dist
if ! commit_with_hooks "mail_notes : sauvegarde des notes"; then
    pause
    step "Contournement du hook (--no-verify) : Gitleaks en CI bloque la PR"
    commit_bypass "mail_notes : sauvegarde des notes"
fi
push_pr "S4 · Sauvegarde des notes (démonstration secret commité)" \
    "Scénario S4 (docs/demonstrations.md) : jeton factice commité volontairement. Attendu : Gitleaks bloque."
watch_checks
info "Réflexe attendu en vrai : révoquer le jeton, puis réécrire l'historique (le secret reste dans Git)."
back_to_branch
