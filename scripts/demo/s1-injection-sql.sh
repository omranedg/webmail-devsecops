#!/usr/bin/env bash
# S1 — Injection SQL ajoutée dans le plugin mail_notes → commit → PR : merge bloqué.
# Le correctif « recherche dans les notes » (scripts/demo/patches/s1-sqli.patch) concatène la saisie
# de l'utilisateur dans la requête SQL. Attendu : hook pre-commit Semgrep, puis en CI Semgrep
# (sévérité haute) → security-gate en échec → commentaire sur la PR, merge impossible.
source "$(dirname "$0")/lib.sh"

title "S1 · Injection SQL dans mail_notes"
new_branch s1-sqli
step "Le développeur ajoute une recherche dans les notes… en concaténant la saisie dans le SQL"
run git apply scripts/demo/patches/s1-sqli.patch
git --no-pager diff --stat
git --no-pager diff -U1 app/plugins/mail_notes/lib/mail_notes_store.php | grep -E '^\+.*(SELECT|LIKE|\$q)' | head -4 || true
pause

step "Commit : les hooks pre-commit (Semgrep, règles maison) refusent l'injection"
git add -A app/plugins/mail_notes
if ! commit_with_hooks "mail_notes : recherche dans les notes"; then
    pause
    step "Le développeur contourne le hook (--no-verify) : la CI doit le rattraper"
    commit_bypass "mail_notes : recherche dans les notes"
fi
push_pr "S1 · Recherche dans les notes (démonstration injection SQL)" \
    "Scénario S1 (docs/demonstrations.md) : injection SQL introduite volontairement. Attendu : security-gate en échec, merge bloqué."
watch_checks
info "Preuves : commentaire « Merge bloqué » sur la PR, onglet Security (alerte Semgrep), DefectDojo."
back_to_branch
