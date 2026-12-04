#!/usr/bin/env bash
# Génère les secrets locaux, jamais commités (deploy/secrets/ et observability/secrets/ sont ignorés par git).
# Idempotent : un secret existant n'est jamais écrasé.
#
# Les fichiers sont en 0644 dans des dossiers en 0700 : Compose (hors Swarm) monte les secrets
# tels quels, et les utilisateurs non-root des conteneurs (82, 70, 101…) doivent pouvoir les lire.
set -euo pipefail
cd "$(dirname "$0")/.."

random() { LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom 2>/dev/null | head -c "$1"; } # tr coupé par head : pas de « Broken pipe »

write() {
    local file="$1" value="$2"
    if [[ -s "$file" ]]; then
        echo "conservé  $file"
    else
        printf '%s' "$value" > "$file"
        chmod 0644 "$file"
        echo "créé      $file"
    fi
}

mkdir -p deploy/secrets observability/secrets
chmod 0700 deploy/secrets observability/secrets

# Pile applicative
write deploy/secrets/db_password.txt          "$(random 32)"
write deploy/secrets/exporter_db_password.txt "$(random 32)"
write deploy/secrets/des_key.txt              "$(random 24)"   # 24 octets exactement (DES-EDE3-CBC)

# Comptes de messagerie de test (utilisés par seed-mail-users.sh, ZAP et k6)
for user in alice bob admin zap k6; do
    write "deploy/secrets/mail_${user}_password.txt" "$(random 20)"
done

# Observabilité
write observability/secrets/grafana_admin_password "$(random 24)"
write observability/secrets/smtp_password          "$(random 24)"
for channel in alertes critique securite; do # vraies URL : scripts/set-discord-webhooks.sh
    write "observability/secrets/discord_${channel}_url" "https://discord.com/api/webhooks/0/A_REMPLACER"
done

# Gestion des vulnérabilités (DefectDojo, profil vuln) : fichier d'environnement lu par Compose
write deploy/secrets/defectdojo_db_password.txt "$(random 32)"
write deploy/secrets/defectdojo.env "$(printf '%s\n' \
    "DD_SECRET_KEY=$(random 50)" \
    "DD_CREDENTIAL_AES_256_KEY=$(random 32)" \
    "DD_ADMIN_PASSWORD=$(random 24)" \
    "DD_DATABASE_URL=postgresql://defectdojo:$(cat deploy/secrets/defectdojo_db_password.txt)@dd-postgres:5432/defectdojo")"
