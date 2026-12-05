#!/usr/bin/env bash
# Synchronise les fichiers non versionnés (configuration, secrets, certificats) de la copie de déploiement
# /srv/webmail avec ceux de la copie de ~omrane, et RÉPARE ce que Docker a abîmé.
#
# Piège corrigé : le dépôt versionne `observability/secrets/.gitkeep`, donc ce dossier existe déjà après le
# clone et l'ancienne copie (« seulement si absent ») ne reprenait rien. Docker a alors créé, à la place
# des fichiers manquants montés un par un (mot de passe SMTP et webhooks Discord d'Alertmanager, mot de
# passe de Grafana), des RÉPERTOIRES vides : Alertmanager ne pouvait plus lire ses secrets et les
# annotations de déploiement de Grafana échouaient (« cat : Est un répertoire »).
#
#   sudo scripts/vm/sync-secrets.sh [/home/omrane/webmail-devsecops]
# Idempotent : un fichier déjà présent n'est jamais écrasé.
set -euo pipefail

SRC="${1:-/home/omrane/webmail-devsecops}"
DEPLOY_DIR="${DEPLOY_DIR:-/srv/webmail}"

[ "$(id -u)" -eq 0 ] || { echo "à lancer avec sudo" >&2; exit 1; }
[ -d "$SRC/deploy/secrets" ] || { echo "copie source introuvable : $SRC (secrets absents)" >&2; exit 1; }
[ -d "$DEPLOY_DIR/.git" ] || { echo "copie de déploiement introuvable : $DEPLOY_DIR" >&2; exit 1; }

repaired=0
sync_file() { # chemin relatif à la racine du dépôt
    local src="$SRC/$1" dst="$DEPLOY_DIR/$1"
    [ -f "$src" ] || return 0
    if [ -d "$dst" ]; then
        rm -rf "$dst"
        repaired=$((repaired + 1))
        echo "     réparé (répertoire créé par Docker) : $1"
    fi
    if [ ! -f "$dst" ]; then
        mkdir -p "$(dirname "$dst")"
        cp -p "$src" "$dst"
        echo "     repris : $1"
    fi
}

for f in deploy/.env observability/.env; do sync_file "$f"; done
while IFS= read -r -d '' f; do
    sync_file "${f#"$SRC"/}"
done < <(find "$SRC/deploy/secrets" "$SRC/deploy/certs" "$SRC/observability/secrets" -type f ! -name .gitkeep -print0)

chown -R ghrunner:ghrunner "$DEPLOY_DIR"
chmod 0700 "$DEPLOY_DIR/deploy/secrets" "$DEPLOY_DIR/observability/secrets"
echo "synchronisation terminée ($repaired répertoire(s) réparé(s))"

# Les conteneurs qui montaient un répertoire à la place du fichier relisent le bon fichier au redémarrage
if [ "$repaired" -gt 0 ]; then
    for c in webmail-alertmanager-1 webmail-grafana-1; do
        docker inspect "$c" > /dev/null 2>&1 && docker restart "$c" > /dev/null && echo "     redémarré : $c"
    done
fi
