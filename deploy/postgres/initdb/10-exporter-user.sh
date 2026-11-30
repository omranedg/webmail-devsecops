#!/bin/sh
# Premier démarrage de PostgreSQL uniquement : rôle en lecture seule pour postgres_exporter.
set -eu

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
  --set=pw="$(cat /run/secrets/exporter_db_password)" <<'SQL'
CREATE ROLE postgres_exporter WITH LOGIN PASSWORD :'pw';
GRANT pg_monitor TO postgres_exporter;
SQL
