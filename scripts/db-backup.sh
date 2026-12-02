#!/usr/bin/env bash
# Back up the store database and uploads from the k3s cluster to the tools server.
# Usage: scripts/db-backup.sh            (files go to ~/backups, last 14 kept)
set -euo pipefail
umask 077
NS=store
DIR="${BACKUP_DIR:-$HOME/backups}"
KEEP="${KEEP:-14}"
TS=$(date -u +%Y%m%d-%H%M%S)
mkdir -p "$DIR"

DB_FILE="$DIR/store-db-$TS.sql.gz"
UP_FILE="$DIR/store-uploads-$TS.tar.gz"

echo "Dumping database..."
# MYSQL_PWD is set inside the pod from its own env: the password never leaves the cluster.
kubectl -n "$NS" exec mysql-0 -c mysql -- sh -c \
  'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysqldump -uroot --single-transaction --routines --triggers --no-tablespaces --databases event_planner' \
  | gzip > "$DB_FILE.part"
mv "$DB_FILE.part" "$DB_FILE"

echo "Archiving uploads..."
kubectl -n "$NS" exec deploy/backend -c backend -- tar -C /app/uploads -czf - . > "$UP_FILE.part"
mv "$UP_FILE.part" "$UP_FILE"

# Sanity check: the dump must end with mysqldump's completion marker.
gunzip -c "$DB_FILE" | tail -1 | grep -q 'Dump completed' || { echo "Backup looks incomplete: $DB_FILE" >&2; exit 1; }

# Keep only the newest $KEEP of each kind
ls -1t "$DIR"/store-db-*.sql.gz 2>/dev/null | tail -n +$((KEEP + 1)) | xargs -r rm -f
ls -1t "$DIR"/store-uploads-*.tar.gz 2>/dev/null | tail -n +$((KEEP + 1)) | xargs -r rm -f

ls -lh "$DB_FILE" "$UP_FILE"
