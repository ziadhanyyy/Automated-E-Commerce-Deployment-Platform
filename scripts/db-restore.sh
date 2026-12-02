#!/usr/bin/env bash
# Restore a backup made by db-backup.sh into the cluster. OVERWRITES current data.
# Usage: scripts/db-restore.sh ~/backups/store-db-XXXX.sql.gz [~/backups/store-uploads-XXXX.tar.gz]
#        scripts/db-restore.sh latest      (newest backups in ~/backups)
set -euo pipefail
NS=store
DIR="${BACKUP_DIR:-$HOME/backups}"

if [[ "${1:-}" == "latest" ]]; then
  DB_FILE=$(ls -1t "$DIR"/store-db-*.sql.gz | head -1)
  UP_FILE=$(ls -1t "$DIR"/store-uploads-*.tar.gz 2>/dev/null | head -1 || true)
else
  DB_FILE="${1:?usage: $0 <db.sql.gz> [uploads.tar.gz] | latest}"
  UP_FILE="${2:-}"
fi
[[ -f "$DB_FILE" ]] || { echo "Not found: $DB_FILE" >&2; exit 1; }

echo "This will OVERWRITE the store database${UP_FILE:+ and uploads} in the cluster with:"
echo "  $DB_FILE"; [[ -n "$UP_FILE" ]] && echo "  $UP_FILE"
read -r -p "Type 'yes' to continue: " ok
[[ "$ok" == "yes" ]] || { echo "Cancelled."; exit 1; }

kubectl -n "$NS" rollout status statefulset/mysql --timeout=5m
echo "Restoring database..."
gunzip -c "$DB_FILE" | kubectl -n "$NS" exec -i mysql-0 -c mysql -- sh -c \
  'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysql -uroot'

if [[ -n "$UP_FILE" ]]; then
  echo "Restoring uploads..."
  kubectl -n "$NS" exec -i deploy/backend -c backend -- tar -C /app/uploads -xzf - < "$UP_FILE"
fi
echo "Restore finished."
