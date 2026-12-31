#!/usr/bin/env bash
set -euo pipefail
umask 077

CONFIG_FILE="${PROXMOX_HOST_BACKUP_ENV_FILE:-/etc/homelab-proxmox-host-backup.env}"
# shellcheck disable=SC1090
source "$CONFIG_FILE"

RETENTION_COUNT="${RETENTION_COUNT:-14}"
HOST_NAME="$(hostname -s)"
TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"
TARGET_DIR="${BACKUP_BASE_DIR}/${BACKUP_SUBDIR}"

mkdir -p "$TARGET_DIR"
chmod 0700 "$TARGET_DIR"
find "$TARGET_DIR" -maxdepth 1 -mindepth 1 -type d -name '.partial-*' -mtime +1 -exec rm -rf {} + || true

STAGE_DIR="$(mktemp -d "${TARGET_DIR}/.partial-${TIMESTAMP}-XXXXXX")"
TMP_DB="$(mktemp /tmp/homelab-pve-config-XXXXXX.db)"
PROMOTED=0
cleanup() {
  rm -f "$TMP_DB" || true
  if [[ "$PROMOTED" -eq 0 && -d "$STAGE_DIR" ]]; then
    rm -rf "$STAGE_DIR" || true
  fi
}
trap cleanup EXIT

echo "[proxmox-host-backup] Starting backup on ${HOST_NAME} -> ${TARGET_DIR}/${TIMESTAMP}"

# 1. Consistent SQLite snapshot of /var/lib/pve-cluster/config.db (copied locally first for NFS safety).
sqlite3 /var/lib/pve-cluster/config.db ".backup '${TMP_DB}'"
[[ -s "$TMP_DB" ]] || { echo "ERROR: Empty pve-config.db backup." >&2; exit 1; }
cp "$TMP_DB" "${STAGE_DIR}/pve-config.db"

# 2. Archive Proxmox & host-local /etc configuration files (only paths that exist).
CANDIDATE_PATHS=(
  etc/pve
  etc/network/interfaces
  etc/network/interfaces.d
  etc/hosts
  etc/hostname
  etc/resolv.conf
  etc/fstab
  etc/corosync
  etc/modprobe.d
  etc/udev/rules.d
  root/.ssh
)
TAR_PATHS=()
for rel in "${CANDIDATE_PATHS[@]}"; do
  if [[ -e "/${rel}" ]]; then
    TAR_PATHS+=("$rel")
  fi
done
tar -C / -czf "${STAGE_DIR}/host-etc.tar.gz" "${TAR_PATHS[@]}"
gzip -t "${STAGE_DIR}/host-etc.tar.gz"

# 3. Quick hardware/ZFS/version reference snapshot for rebuilds.
{
  echo "=== hostname ==="
  hostname -f || hostname
  echo ""
  echo "=== pveversion -v ==="
  pveversion -v || true
  echo ""
  echo "=== zpool list ==="
  zpool list 2>&1 || true
  echo ""
  echo "=== zpool status ==="
  zpool status 2>&1 || true
  echo ""
  echo "=== lsblk ==="
  lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINT,MODEL,SERIAL 2>&1 || true
} >"${STAGE_DIR}/system-info.txt"

echo "$HOST_NAME" >"${STAGE_DIR}/host-name.txt"

# 4. Checksums + completion marker + atomic promotion.
(
  cd "$STAGE_DIR"
  sha256sum pve-config.db host-etc.tar.gz system-info.txt host-name.txt >SHA256SUMS
)
date -u >"${STAGE_DIR}/COMPLETED"
mv "$STAGE_DIR" "${TARGET_DIR}/${TIMESTAMP}"
PROMOTED=1

# 5. Keep newest RETENTION_COUNT completed backups.
mapfile -t completed < <(
  find "$TARGET_DIR" -maxdepth 1 -mindepth 1 -type d -regextype posix-extended \
    -regex ".*/[0-9]{8}T[0-9]{6}Z" -exec test -f "{}/COMPLETED" \; -print \
    | sort -r
)
if (( ${#completed[@]} > RETENTION_COUNT )); then
  rm -rf "${completed[@]:RETENTION_COUNT}"
fi

echo "[proxmox-host-backup] Completed: ${TARGET_DIR}/${TIMESTAMP}"
