#!/usr/bin/env bash
# Crée les comptes de test dans docker-mailserver (idempotent). À lancer après "scripts/compose.sh up -d".
# docker-mailserver attend au moins un compte pour démarrer Dovecot : lancer ce script sans tarder.
set -euo pipefail
cd "$(dirname "$0")/.."

compose=(scripts/compose.sh)

# Attendre que le conteneur réponde
for _ in $(seq 1 30); do
    "${compose[@]}" exec -T mailserver setup email list >/dev/null 2>&1 && break
    sleep 2
done

existing="$("${compose[@]}" exec -T mailserver setup email list 2>/dev/null || true)"

add() {
    local address="$1" password_file="$2"
    if grep -q -- "$address" <<<"$existing"; then
        echo "existe    $address"
    else
        "${compose[@]}" exec -T mailserver setup email add "$address" "$(cat "$password_file")"
        echo "créé      $address"
    fi
}

for user in alice bob admin zap k6; do
    add "$user@lab.local" "deploy/secrets/mail_${user}_password.txt"
done

# Compte d'envoi d'Alertmanager (mot de passe partagé avec observability/secrets/smtp_password)
add alertmanager@lab.local observability/secrets/smtp_password
