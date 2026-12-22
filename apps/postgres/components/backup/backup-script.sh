#!/bin/sh
set -eu
umask 077

BACKUP_ROOT="${BACKUP_ROOT:-/backups}"
BACKUP_SUBDIR="${BACKUP_SUBDIR:-k3s}"
RETENTION_COUNT="${RETENTION_COUNT:-14}"
BACKUP_COMPRESS="${BACKUP_COMPRESS:-true}"

export PGHOST="${PGHOST:-postgres}"
export PGPORT="${PGPORT:-5432}"
export PGUSER="${POSTGRES_USER:?POSTGRES_USER must be set}"
export PGPASSWORD="${POSTGRES_PASSWORD:?POSTGRES_PASSWORD must be set}"
export PGDATABASE="${POSTGRES_DB:-postgres}"
export PGSSLMODE="${PGSSLMODE:-prefer}"

if ! awk -v mp="$BACKUP_ROOT" '$2 == mp && $3 ~ /^nfs/ { found=1 } END { exit !found }' /proc/mounts; then
  echo "ERROR: ${BACKUP_ROOT} is not an active NFS mount; refusing to write backup." >&2
  exit 1
fi

# Retry briefly so kube-router finishes programming NetworkPolicy rules for the new Pod IP.
ready=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if pg_isready -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$PGDATABASE" >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 2
done
if [ "$ready" -ne 1 ]; then
  pg_isready -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$PGDATABASE"
  exit 1
fi

TARGET_DIR="${BACKUP_ROOT}/${BACKUP_SUBDIR}"
mkdir -p "$TARGET_DIR"
chmod 0700 "$TARGET_DIR"

# Clean abandoned staging directories older than 24 hours.
find "$TARGET_DIR" -maxdepth 1 -mindepth 1 -type d -name '.partial-*' -mtime +1 -exec rm -rf {} + || true

TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"
STAGE_DIR="$(mktemp -d "${TARGET_DIR}/.partial-${TIMESTAMP}-XXXXXX")"
PROMOTED=0

cleanup() {
  rc=$?
  if [ "$PROMOTED" -eq 0 ] && [ -n "$STAGE_DIR" ] && [ -d "$STAGE_DIR" ]; then
    rm -rf "$STAGE_DIR" || true
  fi
  exit "$rc"
}
trap cleanup EXIT

echo "[${BACKUP_SUBDIR}] Starting PostgreSQL backup into ${TARGET_DIR}/${TIMESTAMP}"

{
  pg_dumpall --version
  psql -Atc 'SELECT version();'
} >"${STAGE_DIR}/postgres-version.txt"

if [ "$BACKUP_COMPRESS" = "true" ]; then
  DUMP_FILE="cluster.sql.gz"
  RC_FILE="${STAGE_DIR}/.pg_dumpall.rc"
  (
    pg_dumpall --clean --if-exists
    printf '%s\n' "$?" >"$RC_FILE"
  ) | gzip -c >"${STAGE_DIR}/${DUMP_FILE}"
  dump_rc="$(cat "$RC_FILE")"
  rm -f "$RC_FILE"
  if [ "$dump_rc" -ne 0 ]; then
    echo "ERROR: pg_dumpall exited with status ${dump_rc}" >&2
    exit "$dump_rc"
  fi
  gzip -t "${STAGE_DIR}/${DUMP_FILE}"
else
  DUMP_FILE="cluster.sql"
  pg_dumpall --clean --if-exists >"${STAGE_DIR}/${DUMP_FILE}"
fi

if [ ! -s "${STAGE_DIR}/${DUMP_FILE}" ]; then
  echo "ERROR: Dump file ${DUMP_FILE} is empty." >&2
  exit 1
fi

(
  cd "$STAGE_DIR"
  sha256sum "$DUMP_FILE" postgres-version.txt >SHA256SUMS
)

date -u >"${STAGE_DIR}/COMPLETED"
mv "$STAGE_DIR" "${TARGET_DIR}/${TIMESTAMP}"
PROMOTED=1

# Count-based retention: keep the newest RETENTION_COUNT completed backups.
retained=0
for dir in $(find "$TARGET_DIR" -maxdepth 1 -mindepth 1 -type d -name '20*T*Z' -exec test -f "{}/COMPLETED" \; -print | sort -r); do
  retained=$((retained + 1))
  if [ "$retained" -gt "$RETENTION_COUNT" ]; then
    echo "[${BACKUP_SUBDIR}] Pruning expired backup: ${dir}"
    rm -rf "$dir"
  fi
done

size_bytes="$(wc -c <"${TARGET_DIR}/${TIMESTAMP}/${DUMP_FILE}" | tr -d ' ')"
echo "[${BACKUP_SUBDIR}] Backup completed: ${TARGET_DIR}/${TIMESTAMP}/${DUMP_FILE} (${size_bytes} bytes, retention=${RETENTION_COUNT})"
