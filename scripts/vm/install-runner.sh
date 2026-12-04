#!/usr/bin/env bash
# Runner GitHub Actions auto-hébergé de la VM webmail (blocs 0 et 3). À lancer dans la VM :
#   sudo scripts/vm/install-runner.sh [copie existante du dépôt, par défaut ~omrane/webmail-devsecops]
#
# Ce que fait le script (idempotent) :
#   1. utilisateur système "ghrunner" sans sudo, membre du groupe docker (il pilote la pile) ;
#   2. copie de déploiement /srv/webmail : clone du dépôt public, plus deploy/.env, les secrets et les
#      certificats repris de la copie existante (jamais par git). La pile se pilote ensuite depuis là :
#        sudo -u ghrunner /srv/webmail/scripts/compose.sh ps
#   3. runner v2.338.2 dans /opt/actions-runner, archive vérifiée par SHA-256 avant extraction.
# Ce qu'il ne fait pas : l'enregistrement auprès de GitHub (jeton à usage unique, valable 1 h, à
# saisir soi-même) et le service systemd. Les commandes sont affichées à la fin.
#
# Sécurité : dépôt public, donc le runner ne sert qu'aux jobs "deploy", "rollback-dast" et
# "publish-results", déclenchés par un push sur main (branche protégée, PR + security-gate
# obligatoires) ; jamais par un pull_request. Les PR de contributeurs externes attendent une approbation.
set -euo pipefail

RUNNER_VERSION=2.338.2
RUNNER_SHA256=baebf204307bac6193480852732f0aba2ae97b6c5597c244f4d5558390147c40
REPO=omranedg/webmail-devsecops
SRC="${1:-/home/omrane/webmail-devsecops}"
DEPLOY_DIR=/srv/webmail
RUNNER_DIR=/opt/actions-runner

[ "$(id -u)" -eq 0 ] || { echo "à lancer avec sudo" >&2; exit 1; }
[ -d "$SRC/deploy/secrets" ] || { echo "copie existante introuvable : $SRC (secrets absents)" >&2; exit 1; }

echo "1/3  utilisateur ghrunner"
id ghrunner > /dev/null 2>&1 ||
    useradd --system --create-home --home-dir /var/lib/ghrunner --shell /bin/bash ghrunner
usermod -aG docker ghrunner

echo "2/3  copie de déploiement $DEPLOY_DIR"
[ -d "$DEPLOY_DIR/.git" ] || git clone --quiet "https://github.com/$REPO.git" "$DEPLOY_DIR"
for path in deploy/.env deploy/secrets deploy/certs observability/.env observability/secrets; do
    if [ -e "$SRC/$path" ] && [ ! -e "$DEPLOY_DIR/$path" ]; then
        cp -a "$SRC/$path" "$DEPLOY_DIR/$path"
        echo "     repris $path"
    fi
done
chown -R ghrunner:ghrunner "$DEPLOY_DIR"
chmod 0700 "$DEPLOY_DIR/deploy/secrets" "$DEPLOY_DIR/observability/secrets" 2> /dev/null || true

echo "3/3  runner $RUNNER_VERSION dans $RUNNER_DIR"
if [ ! -x "$RUNNER_DIR/config.sh" ]; then
    archive="actions-runner-linux-x64-$RUNNER_VERSION.tar.gz"
    tmp=$(mktemp -d)
    curl -fsSL -o "$tmp/$archive" "https://github.com/actions/runner/releases/download/v$RUNNER_VERSION/$archive"
    echo "$RUNNER_SHA256  $tmp/$archive" | sha256sum --check --quiet
    mkdir -p "$RUNNER_DIR"
    tar -xzf "$tmp/$archive" -C "$RUNNER_DIR"
    rm -rf "$tmp"
    "$RUNNER_DIR/bin/installdependencies.sh" > /dev/null
fi
chown -R ghrunner:ghrunner "$RUNNER_DIR"

cat << EOF

Installation terminée. Il reste trois commandes à lancer soi-même :

  1. Jeton d'enregistrement (sur le poste, dans WSL ; valable 1 h, à usage unique) :
       gh api -X POST repos/$REPO/actions/runners/registration-token --jq .token

  2. Enregistrement puis service (dans la VM, en collant le jeton à la place de JETON) :
       sudo -u ghrunner $RUNNER_DIR/config.sh --unattended --replace \\
            --url https://github.com/$REPO --name webmail-vm --labels webmail-vm --token JETON
       cd $RUNNER_DIR && sudo ./svc.sh install ghrunner && sudo ./svc.sh start

  3. Activation des jobs de déploiement (sur le poste) :
       gh variable set SELF_HOSTED_RUNNER --body true -R $REPO

Ensuite, la pile se pilote depuis $DEPLOY_DIR (sudo -u ghrunner $DEPLOY_DIR/scripts/compose.sh …) :
la copie de ~omrane reste pour l'édition, mais ne doit plus lancer "up" (mêmes conteneurs).
EOF
