#!/usr/bin/env bash
# S5 — Dépendance Composer vulnérable : Trivy la signale ; bloquée si un correctif existe, sinon
# acceptation de risque (security/exceptions.yaml).
# PHPMailer 6.4.1 : CVE-2021-34551 (exécution de code) et CVE-2021-3603, classées hautes par Trivy, corrigées en 6.5.0.
source "$(dirname "$0")/lib.sh"

title "S5 · Dépendance vulnérable"
new_branch s5-dependance
step "Ajout de phpmailer/phpmailer 6.4.1 (version vulnérable) au composer.json de l'outillage"
# Composer ≥ 2.9 refuse par défaut une version qui a un avis de sécurité (défense en profondeur côté
# développeur) : on lève ce blocage ici, exprès, pour que la chaîne CI soit seule à devoir l'arrêter.
run docker run --rm -u "$(id -u):$(id -g)" -e COMPOSER_HOME=/tmp/composer -v "$PWD":/app -w /app \
    "$COMPOSER_IMAGE" require --no-interaction --no-progress --quiet --no-install --no-scripts \
    --no-security-blocking phpmailer/phpmailer:6.4.1
git --no-pager diff --stat

step "Ce que verra la CI : Trivy sur composer.lock"
docker run --rm -v "$PWD":/src:ro "$TRIVY_IMAGE" fs --quiet --scanners vuln --severity HIGH,CRITICAL \
    --pkg-types library /src/composer.lock 2>/dev/null | grep -E 'phpmailer|CVE-|Total' | head -12 || true
pause

git add composer.json composer.lock
commit_with_hooks "outillage : envoi d'e-mails de test avec PHPMailer" || commit_bypass "outillage : envoi d'e-mails de test avec PHPMailer"
push_pr "S5 · PHPMailer 6.4.1 (démonstration dépendance vulnérable)" \
    "Scénario S5 (docs/demonstrations.md) : dépendance avec CVE corrigée en 6.5.0. Attendu : SCA bloquante (correctif disponible)."
watch_checks
info "Correction : composer require phpmailer/phpmailer:^6.5 ; Dependabot propose aussi la mise à jour."
info "Sans correctif disponible : avertissement seulement, et acceptation de risque datée dans security/exceptions.yaml."
back_to_branch
