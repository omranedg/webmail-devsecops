#!/usr/bin/env bash
# Point d'entrée unique pour Docker Compose (projet "webmail").
# Fusionne la stack applicative, l'observabilité, DefectDojo (profil vuln) et Falco (profil runtime),
# avec les deux fichiers .env.
#   scripts/compose.sh up -d --build
#   scripts/compose.sh ps
#   scripts/compose.sh logs -f roundcube
#   scripts/compose.sh --profile vuln --profile runtime up -d
set -euo pipefail
cd "$(dirname "$0")/.."

args=(-p webmail --project-directory deploy -f deploy/compose.app.yml)
[[ -f deploy/compose.observability.yml ]] && args+=(-f deploy/compose.observability.yml)
[[ -f deploy/compose.vuln.yml ]] && args+=(-f deploy/compose.vuln.yml)       # profil vuln : DefectDojo
[[ -f deploy/compose.runtime.yml ]] && args+=(-f deploy/compose.runtime.yml) # profil runtime : Falco
[[ -f deploy/.env ]] && args+=(--env-file deploy/.env)
[[ -f observability/.env ]] && args+=(--env-file observability/.env)

exec docker compose "${args[@]}" "$@"
