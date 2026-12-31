#!/usr/bin/env bash
# Run sqlcmd inside the compose container. Usage: scripts/sql.sh [sqlcmd args]
set -euo pipefail
exec docker compose exec -T sqlserver bash -c \
  '/opt/mssql-tools18/bin/sqlcmd -C -b -I -S localhost -U sa -P "$MSSQL_SA_PASSWORD" "$@"' _ "$@"
