#!/usr/bin/env bash
# Enregistre le runner auto-hébergé auprès de GitHub puis installe son service (à lancer dans la VM,
# après scripts/vm/install-runner.sh). Le jeton d'enregistrement est saisi sans écho : il est valable
# 1 h, à usage unique, et n'est jamais écrit sur le disque.
#
# Jeton, sur le poste (dans WSL) :
#   gh api -X POST repos/omranedg/webmail-devsecops/actions/runners/registration-token --jq .token
set -euo pipefail

REPO="${REPO:-omranedg/webmail-devsecops}"
RUNNER_DIR="${RUNNER_DIR:-/opt/actions-runner}"

[[ -x "$RUNNER_DIR/config.sh" ]] || { echo "runner absent : lancer d'abord sudo scripts/vm/install-runner.sh" >&2; exit 1; }
read -rsp "Jeton d'enregistrement (collé, invisible) : " token
echo
[[ -n "$token" ]] || { echo "jeton vide" >&2; exit 1; }

# config.sh n'accepte le jeton qu'en argument : visible dans ps pendant une seconde, sans conséquence
# pour un jeton à usage unique
sudo -u ghrunner "$RUNNER_DIR/config.sh" --unattended --replace \
    --url "https://github.com/$REPO" --name webmail-vm --labels webmail-vm --token "$token"
unset token

cd "$RUNNER_DIR"
sudo ./svc.sh install ghrunner
sudo ./svc.sh start
sudo ./svc.sh status | sed -n 1,6p

cat << EOF

Runner enregistré et démarré. Dernière étape, sur le poste (active les jobs de déploiement) :
  gh variable set SELF_HOSTED_RUNNER --body true -R $REPO
EOF
