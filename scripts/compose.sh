#!/usr/bin/env bash
# Point d'entrée unique pour Docker Compose (projet "webmail").
# Fusionne la stack applicative et la stack d'observabilité, avec les deux fichiers .env.
#   scripts/compose.sh up -d --build
#   scripts/compose.sh ps
#   scripts/compose.sh logs -f roundcube
set -euo pipefail
cd "$(dirname "$0")/.."

args=(-p webmail --project-directory deploy -f deploy/compose.app.yml)
[[ -f deploy/compose.observability.yml ]] && args+=(-f deploy/compose.observability.yml)
[[ -f deploy/.env ]] && args+=(--env-file deploy/.env)
[[ -f observability/.env ]] && args+=(--env-file observability/.env)

exec docker compose "${args[@]}" "$@"
