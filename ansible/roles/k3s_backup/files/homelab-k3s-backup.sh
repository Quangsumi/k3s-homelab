#!/usr/bin/env bash
set -euo pipefail
umask 077

CONFIG_FILE="${K3S_BACKUP_ENV_FILE:-/etc/homelab-k3s-backup.env}"
# shellcheck disable=SC1090
source "$CONFIG_FILE"

RETENTION_COUNT="${RETENTION_COUNT:-28}"
K3S_BIN="${K3S_BIN:-/usr/local/bin/k3s}"
TOKEN_FILE="${TOKEN_FILE:-/var/lib/rancher/k3s/server/token}"
CONFIG_DIR="${CONFIG_DIR:-/etc/rancher/k3s}"
SERVICE_FILE="${SERVICE_FILE:-/etc/systemd/system/k3s.service}"
SERVICE_ENV_FILE="${SERVICE_ENV_FILE:-/etc/systemd/system/k3s.service.env}"
SERVICE_DROPIN_DIR="${SERVICE_DROPIN_DIR:-/etc/systemd/system/k3s.service.d}"

TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$BACKUP_DIR"
chmod 0700 "$BACKUP_DIR"
find "$BACKUP_DIR" -maxdepth 1 -mindepth 1 -type d -name '.partial-*' -mtime +1 -exec rm -rf {} + || true

STAGE_DIR="$(mktemp -d "${BACKUP_DIR}/.partial-${TIMESTAMP}-XXXXXX")"
TMP_SNAP_DIR="$(mktemp -d /tmp/homelab-k3s-snap-XXXXXX)"
PROMOTED=0
cleanup() {
  rm -rf "$TMP_SNAP_DIR" || true
  if [[ "$PROMOTED" -eq 0 && -d "$STAGE_DIR" ]]; then
    rm -rf "$STAGE_DIR" || true
  fi
}
trap cleanup EXIT

echo "[k3s-backup] Starting backup on $(hostname -s) -> ${BACKUP_DIR}/${TIMESTAMP}"

# 1. Take an on-demand embedded etcd snapshot locally, then stage it on Hydra.
"$K3S_BIN" etcd-snapshot save --dir "$TMP_SNAP_DIR" --name "etcd-snapshot"
SNAP_FILE="$(find "$TMP_SNAP_DIR" -maxdepth 1 -type f -name 'etcd-snapshot*' | head -n 1)"
[[ -n "$SNAP_FILE" && -s "$SNAP_FILE" ]] || { echo "ERROR: etcd snapshot failed or is empty." >&2; exit 1; }
cp "$SNAP_FILE" "${STAGE_DIR}/etcd-snapshot"

# 2. Save server token (required to decrypt/restore cluster state).
[[ -r "$TOKEN_FILE" ]] || { echo "ERROR: Missing K3s server token at ${TOKEN_FILE}" >&2; exit 1; }
cp "$TOKEN_FILE" "${STAGE_DIR}/server-token"

# 3. Archive K3s config directory (and systemd drop-in dir if present).
TAR_PATHS=("${CONFIG_DIR#/}")
if [[ -d "$SERVICE_DROPIN_DIR" ]]; then
  TAR_PATHS+=("${SERVICE_DROPIN_DIR#/}")
fi
tar -C / -czf "${STAGE_DIR}/k3s-config.tar.gz" "${TAR_PATHS[@]}"

# 4. Save systemd unit, service env, K3s version, and source node name.
cp "$SERVICE_FILE" "${STAGE_DIR}/k3s-service.txt"
if [[ -f "$SERVICE_ENV_FILE" ]]; then
  cp "$SERVICE_ENV_FILE" "${STAGE_DIR}/k3s.service.env"
else
  : >"${STAGE_DIR}/k3s.service.env"
fi
"$K3S_BIN" --version >"${STAGE_DIR}/k3s-version.txt"
hostname -s >"${STAGE_DIR}/source-node.txt"

# 5. Checksums + completion marker + atomic promotion.
(
  cd "$STAGE_DIR"
  sha256sum etcd-snapshot server-token k3s-config.tar.gz k3s-service.txt k3s-version.txt source-node.txt k3s.service.env >SHA256SUMS
)
date -u >"${STAGE_DIR}/COMPLETED"
mv "$STAGE_DIR" "${BACKUP_DIR}/${TIMESTAMP}"
PROMOTED=1

# 6. Prune oldest completed backups beyond retention count.
mapfile -t completed < <(
  find "$BACKUP_DIR" -maxdepth 1 -mindepth 1 -type d -regextype posix-extended \
    -regex ".*/[0-9]{8}T[0-9]{6}Z" -exec test -f "{}/COMPLETED" \; -print \
    | sort -r
)
if (( ${#completed[@]} > RETENTION_COUNT )); then
  rm -rf "${completed[@]:RETENTION_COUNT}"
fi

echo "[k3s-backup] Completed: ${BACKUP_DIR}/${TIMESTAMP}"
