#!/usr/bin/env bash
set -euo pipefail
umask 077

if [[ $# -ne 1 || -z "${1:-}" ]]; then
  echo "Usage: $0 <instance-name>" >&2
  exit 2
fi

INSTANCE_NAME="$1"
CONFIG_FILE="/etc/homelab-postgres-backup/${INSTANCE_NAME}.env"
# shellcheck disable=SC1090
source "$CONFIG_FILE"

if [[ -n "${PG_ENV_FILE:-}" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "$PG_ENV_FILE"
  set +a
fi

RETENTION_COUNT="${RETENTION_COUNT:-14}"
BACKUP_COMPRESS="${BACKUP_COMPRESS:-true}"
TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"
TARGET_DIR="${BACKUP_BASE_DIR}/${BACKUP_SUBDIR}"

mkdir -p "$TARGET_DIR"
chmod 0700 "$TARGET_DIR"
find "$TARGET_DIR" -maxdepth 1 -mindepth 1 -type d -name '.partial-*' -mtime +1 -exec rm -rf {} + || true

STAGE_DIR="$(mktemp -d "${TARGET_DIR}/.partial-${TIMESTAMP}-XXXXXX")"
PROMOTED=0
trap 'if [[ "$PROMOTED" -eq 0 && -d "$STAGE_DIR" ]]; then rm -rf "$STAGE_DIR"; fi' EXIT

CONTAINER_ID=""
case "$BACKUP_MODE" in
  docker_compose)
    CONTAINER_ID="$(docker compose --project-directory "$COMPOSE_DIR" ps --status running -q "$COMPOSE_SERVICE" | head -n 1)"
    [[ -n "$CONTAINER_ID" ]] || { echo "ERROR: Compose service '${COMPOSE_SERVICE}' is not running." >&2; exit 1; }
    ;;
  docker)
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
  if [[ "$BACKUP_MODE" == "local" ]]; then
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
  else
    docker exec "$CONTAINER_ID" pg_dumpall --version
    docker exec "$CONTAINER_ID" psql -U "$PG_USER" -d postgres -Atc 'SELECT version();'
  fi
}

run_pg_dumpall() {
  if [[ "$BACKUP_MODE" == "local" ]]; then
    local args=(--clean --if-exists -U "$PG_USER")
    [[ -n "${PG_HOST:-}" ]] && args=(-h "$PG_HOST" "${args[@]}")
    [[ -n "${PG_PORT:-}" ]] && args=(-p "$PG_PORT" "${args[@]}")
    if [[ -n "${PG_RUN_AS_USER:-}" && -z "${PG_HOST:-}" ]]; then
      runuser -u "$PG_RUN_AS_USER" -- pg_dumpall "${args[@]}"
    else
      pg_dumpall "${args[@]}"
    fi
  else
    docker exec "$CONTAINER_ID" pg_dumpall --clean --if-exists -U "$PG_USER"
  fi
}

echo "[${INSTANCE_NAME}] Starting backup -> ${TARGET_DIR}/${TIMESTAMP}"
run_pg_version >"${STAGE_DIR}/postgres-version.txt"

if [[ "$BACKUP_COMPRESS" == "true" ]]; then
  DUMP_FILE="cluster.sql.gz"
  run_pg_dumpall | gzip -c >"${STAGE_DIR}/${DUMP_FILE}"
  gzip -t "${STAGE_DIR}/${DUMP_FILE}"
else
  DUMP_FILE="cluster.sql"
  run_pg_dumpall >"${STAGE_DIR}/${DUMP_FILE}"
fi

[[ -s "${STAGE_DIR}/${DUMP_FILE}" ]] || { echo "ERROR: Dump file is empty." >&2; exit 1; }

(cd "$STAGE_DIR" && sha256sum "$DUMP_FILE" postgres-version.txt >SHA256SUMS)
date -u >"${STAGE_DIR}/COMPLETED"
mv "$STAGE_DIR" "${TARGET_DIR}/${TIMESTAMP}"
PROMOTED=1

mapfile -t completed < <(
  find "$TARGET_DIR" -maxdepth 1 -mindepth 1 -type d -regextype posix-extended \
    -regex ".*/[0-9]{8}T[0-9]{6}Z" -exec test -f "{}/COMPLETED" \; -print \
    | sort -r
)
if (( ${#completed[@]} > RETENTION_COUNT )); then
  rm -rf "${completed[@]:RETENTION_COUNT}"
fi

echo "[${INSTANCE_NAME}] Completed: ${TARGET_DIR}/${TIMESTAMP}/${DUMP_FILE}"
