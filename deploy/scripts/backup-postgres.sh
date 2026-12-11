#!/usr/bin/env bash
# Backup PostgreSQL bằng pg_dump (định dạng custom), giữ lại N ngày.
# Cần biến: PGHOST, PGUSER, PGDATABASE (mật khẩu trong ~/.pgpass)
set -euo pipefail

BACKUP_DIR="${BACKUP_DIR:-/var/backups/postgres}"
RETENTION_DAYS="${RETENTION_DAYS:-7}"
DB="${PGDATABASE:?Cần đặt PGDATABASE}"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="${BACKUP_DIR}/${DB}-${TS}.dump"

mkdir -p "$BACKUP_DIR"
pg_dump -Fc -f "$OUT" "$DB"
pg_restore -l "$OUT" >/dev/null   # xác nhận file dump đọc được
find "$BACKUP_DIR" -name "${DB}-*.dump" -mtime +"$RETENTION_DAYS" -delete
echo "Backup OK: $OUT"
