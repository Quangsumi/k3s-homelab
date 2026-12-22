#!/usr/bin/env bash
set -euo pipefail
umask 077

if [[ $# -ne 1 || -z "${1:-}" ]]; then
  echo "Usage: $0 <instance-name>" >&2
  exit 2
fi

INSTANCE_NAME="$1"
CONFIG_DIR="${POSTGRES_BACKUP_CONFIG_DIR:-/etc/homelab-postgres-backup}"
CONFIG_FILE="${CONFIG_DIR}/${INSTANCE_NAME}.env"

if [[ ! -r "$CONFIG_FILE" ]]; then
  echo "ERROR: Missing or unreadable backup config: $CONFIG_FILE" >&2
  exit 1
fi

# shellcheck disable=SC1090
source "$CONFIG_FILE"

if [[ -n "${PG_ENV_FILE:-}" ]]; then
  if [[ ! -r "$PG_ENV_FILE" ]]; then
    echo "ERROR: Configured PG_ENV_FILE is missing or unreadable: $PG_ENV_FILE" >&2
    exit 1
  fi
  set -a
  # shellcheck disable=SC1090
  source "$PG_ENV_FILE"
  set +a
fi

: "${BACKUP_MODE:?BACKUP_MODE must be set}"
: "${BACKUP_DEST_TYPE:?BACKUP_DEST_TYPE must be set}"
: "${BACKUP_BASE_DIR:?BACKUP_BASE_DIR must be set}"
: "${BACKUP_SUBDIR:?BACKUP_SUBDIR must be set}"
: "${PG_USER:?PG_USER must be set}"

RETENTION_COUNT="${RETENTION_COUNT:-14}"
BACKUP_COMPRESS="${BACKUP_COMPRESS:-true}"
TEXTFILE_DIR="${TEXTFILE_DIR:-/var/lib/node_exporter/textfile_collector}"

START_EPOCH="$(date +%s)"
TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"
STAGE_DIR=""
PROMOTED=0
LAST_SIZE_BYTES=0
RETAINED_COUNT=0

LOCK_FILE="/run/lock/homelab-postgres-backup-${INSTANCE_NAME}.lock"
mkdir -p "$(dirname "$LOCK_FILE")"
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  echo "ERROR: Backup for instance '${INSTANCE_NAME}' is already running." >&2
  exit 1
fi

write_metrics() {
  local exit_code="$1"
  local end_epoch duration prom_file tmp_file prev_success success_ts

  if [[ -z "$TEXTFILE_DIR" || ! -d "$TEXTFILE_DIR" || ! -w "$TEXTFILE_DIR" ]]; then
    return 0
  fi

  end_epoch="$(date +%s)"
  duration=$((end_epoch - START_EPOCH))
  prom_file="${TEXTFILE_DIR}/postgres_backup_${INSTANCE_NAME}.prom"
  tmp_file="${prom_file}.tmp.$$"

  prev_success=0
  if [[ -r "$prom_file" ]]; then
    prev_success="$(awk '/^lab_postgres_backup_last_success_timestamp_seconds\{/ { print $2; exit }' "$prom_file" 2>/dev/null || echo 0)"
    prev_success="${prev_success:-0}"
  fi

  if [[ "$exit_code" -eq 0 ]]; then
    success_ts="$end_epoch"
  else
    success_ts="$prev_success"
  fi

  cat >"$tmp_file" <<EOF
# HELP lab_postgres_backup_last_run_timestamp_seconds Unix timestamp of the last PostgreSQL backup run.
# TYPE lab_postgres_backup_last_run_timestamp_seconds gauge
lab_postgres_backup_last_run_timestamp_seconds{instance="${INSTANCE_NAME}"} ${end_epoch}
# HELP lab_postgres_backup_last_success_timestamp_seconds Unix timestamp of the last successful PostgreSQL backup.
# TYPE lab_postgres_backup_last_success_timestamp_seconds gauge
lab_postgres_backup_last_success_timestamp_seconds{instance="${INSTANCE_NAME}"} ${success_ts}
# HELP lab_postgres_backup_last_exit_code Exit code of the last PostgreSQL backup run (0 = success).
# TYPE lab_postgres_backup_last_exit_code gauge
lab_postgres_backup_last_exit_code{instance="${INSTANCE_NAME}"} ${exit_code}
# HELP lab_postgres_backup_duration_seconds Duration in seconds of the last PostgreSQL backup run.
# TYPE lab_postgres_backup_duration_seconds gauge
lab_postgres_backup_duration_seconds{instance="${INSTANCE_NAME}"} ${duration}
# HELP lab_postgres_backup_last_size_bytes Size in bytes of the last PostgreSQL dump file.
# TYPE lab_postgres_backup_last_size_bytes gauge
lab_postgres_backup_last_size_bytes{instance="${INSTANCE_NAME}"} ${LAST_SIZE_BYTES}
# HELP lab_postgres_backup_retained_count Number of completed PostgreSQL backups retained for this instance.
# TYPE lab_postgres_backup_retained_count gauge
lab_postgres_backup_retained_count{instance="${INSTANCE_NAME}"} ${RETAINED_COUNT}
EOF
  chmod 0644 "$tmp_file"
  mv -f "$tmp_file" "$prom_file"
}

cleanup() {
  local rc=$?
  if [[ "$PROMOTED" -eq 0 && -n "$STAGE_DIR" && -d "$STAGE_DIR" ]]; then
    rm -rf "$STAGE_DIR" || true
  fi
  write_metrics "$rc" || true
  exit "$rc"
}
trap cleanup EXIT

if [[ "$BACKUP_DEST_TYPE" == "nfs" ]]; then
  # Access the mountpoint first so systemd automount triggers before checking FSTYPE.
  ls -d "${BACKUP_BASE_DIR}/." >/dev/null
  if ! findmnt -n -o FSTYPE "$BACKUP_BASE_DIR" | grep -q '^nfs'; then
    echo "ERROR: ${BACKUP_BASE_DIR} is not an active NFS mount; refusing to write to local disk." >&2
    exit 1
  fi
fi

TARGET_DIR="${BACKUP_BASE_DIR}/${BACKUP_SUBDIR}"
mkdir -p "$TARGET_DIR"
chmod 0700 "$TARGET_DIR"

# Remove abandoned staging directories older than 24 hours.
find "$TARGET_DIR" -maxdepth 1 -mindepth 1 -type d -name '.partial-*' -mtime +1 -exec rm -rf {} + || true

STAGE_DIR="$(mktemp -d "${TARGET_DIR}/.partial-${TIMESTAMP}-XXXXXX")"

CONTAINER_ID=""
case "$BACKUP_MODE" in
  docker_compose)
    : "${COMPOSE_DIR:?COMPOSE_DIR must be set for docker_compose mode}"
    : "${COMPOSE_SERVICE:?COMPOSE_SERVICE must be set for docker_compose mode}"
    CONTAINER_ID="$(docker compose --project-directory "$COMPOSE_DIR" ps --status running -q "$COMPOSE_SERVICE" | head -n 1)"
    if [[ -z "$CONTAINER_ID" ]]; then
      echo "ERROR: No running container found for compose service '${COMPOSE_SERVICE}' in ${COMPOSE_DIR}" >&2
      exit 1
    fi
    ;;
  docker)
    : "${CONTAINER_NAME:?CONTAINER_NAME must be set for docker mode}"
    if [[ "$(docker inspect -f '{{.State.Running}}' "$CONTAINER_NAME" 2>/dev/null || echo false)" != "true" ]]; then
      echo "ERROR: Docker container '${CONTAINER_NAME}' is not running." >&2
      exit 1
    fi
    CONTAINER_ID="$CONTAINER_NAME"
    ;;
  local)
    ;;
  *)
    echo "ERROR: Unsupported BACKUP_MODE '${BACKUP_MODE}'" >&2
    exit 1
    ;;
esac

run_pg_version() {
  case "$BACKUP_MODE" in
    docker_compose|docker)
      docker exec "$CONTAINER_ID" pg_dumpall --version
      docker exec "$CONTAINER_ID" psql -U "$PG_USER" -d postgres -Atc 'SELECT version();'
      ;;
    local)
      local args=(-U "$PG_USER" -d postgres -Atc 'SELECT version();')
      [[ -n "${PG_HOST:-}" ]] && args=(-h "$PG_HOST" "${args[@]}")
      [[ -n "${PG_PORT:-}" ]] && args=(-p "$PG_PORT" "${args[@]}")
      if [[ -n "${PG_RUN_AS_USER:-}" && -z "${PG_HOST:-}" ]]; then
        runuser -u "$PG_RUN_AS_USER" -- pg_dumpall --version
        runuser -u "$PG_RUN_AS_USER" -- psql "${args[@]}"
      else
        pg_dumpall --version
        psql "${args[@]}"
      fi
      ;;
  esac
}

run_pg_dumpall() {
  case "$BACKUP_MODE" in
    docker_compose|docker)
      docker exec "$CONTAINER_ID" pg_dumpall --clean --if-exists -U "$PG_USER"
      ;;
    local)
      local args=(--clean --if-exists -U "$PG_USER")
      [[ -n "${PG_HOST:-}" ]] && args=(-h "$PG_HOST" "${args[@]}")
      [[ -n "${PG_PORT:-}" ]] && args=(-p "$PG_PORT" "${args[@]}")
      if [[ -n "${PG_RUN_AS_USER:-}" && -z "${PG_HOST:-}" ]]; then
        runuser -u "$PG_RUN_AS_USER" -- pg_dumpall "${args[@]}"
      else
        pg_dumpall "${args[@]}"
      fi
      ;;
  esac
}

echo "[${INSTANCE_NAME}] Starting PostgreSQL backup into ${TARGET_DIR}/${TIMESTAMP}"
run_pg_version >"${STAGE_DIR}/postgres-version.txt"

if [[ "$BACKUP_COMPRESS" == "true" ]]; then
  DUMP_FILE="cluster.sql.gz"
  run_pg_dumpall | gzip -c >"${STAGE_DIR}/${DUMP_FILE}"
  gzip -t "${STAGE_DIR}/${DUMP_FILE}"
else
  DUMP_FILE="cluster.sql"
  run_pg_dumpall >"${STAGE_DIR}/${DUMP_FILE}"
fi

if [[ ! -s "${STAGE_DIR}/${DUMP_FILE}" ]]; then
  echo "ERROR: Dump file ${DUMP_FILE} is empty." >&2
  exit 1
fi

LAST_SIZE_BYTES="$(stat -c '%s' "${STAGE_DIR}/${DUMP_FILE}")"

(
  cd "$STAGE_DIR"
  sha256sum "$DUMP_FILE" postgres-version.txt >SHA256SUMS
)

date -u >"${STAGE_DIR}/COMPLETED"
mv "$STAGE_DIR" "${TARGET_DIR}/${TIMESTAMP}"
PROMOTED=1

# Count-based retention: keep the newest RETENTION_COUNT completed backups.
mapfile -t completed_backups < <(
  find "$TARGET_DIR" -maxdepth 1 -mindepth 1 -type d -regextype posix-extended \
    -regex ".*/[0-9]{8}T[0-9]{6}Z" -exec test -f "{}/COMPLETED" \; -print \
    | sort -r
)

RETAINED_COUNT="${#completed_backups[@]}"
if (( RETAINED_COUNT > RETENTION_COUNT )); then
  for old_dir in "${completed_backups[@]:RETENTION_COUNT}"; do
    echo "[${INSTANCE_NAME}] Pruning expired backup: ${old_dir}"
    rm -rf "$old_dir"
  done
  RETAINED_COUNT="$RETENTION_COUNT"
fi

echo "[${INSTANCE_NAME}] Backup completed: ${TARGET_DIR}/${TIMESTAMP}/${DUMP_FILE} (${LAST_SIZE_BYTES} bytes, retained=${RETAINED_COUNT})"
