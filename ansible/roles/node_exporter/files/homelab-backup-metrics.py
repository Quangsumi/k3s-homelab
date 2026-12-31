#!/usr/bin/env python3
"""Emit unified backup status metrics for all Hydra backup shares to Node Exporter textfile collector."""

from datetime import datetime, timezone
import glob
import json
import os
import re
import sys
import tempfile
import time

OUT_DIR = "/var/lib/node_exporter/textfile_collector"
OUT_FILE = os.path.join(OUT_DIR, "backups.prom")

POSTGRES_ROOT = "/export/postgres-backups"
PROXMOX_DUMP_DIR = "/export/proxmox-backups/dump"
PROXMOX_HOST_CONFIGS_ROOT = "/export/proxmox-backups/host-configs"
LONGHORN_VOLUMES_GLOB = "/export/longhorn-backups/backupstore/volumes/*/*/pvc-*/volume.cfg"
K3S_ROOT = "/export/k3s-backups"

TS_DIR_RE = re.compile(r"^(\d{8}T\d{6}Z)$")
PARTIAL_DIR_RE = re.compile(r"^\.partial-(\d{8}T\d{6}Z)-")
VZDUMP_RE = re.compile(
    r"^vzdump-(qemu|lxc)-(\d+)-(\d{4}_\d{2}_\d{2}-\d{2}_\d{2}_\d{2})\."
    r"(vma\.zst|vma\.gz|vma\.lzo|tar\.zst|tar\.gz|tar\.lzo|log)$"
)


def esc(val: str) -> str:
    return str(val).replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ").strip()


def parse_utc_ts(ts_str: str) -> int:
    return int(datetime.strptime(ts_str, "%Y%m%dT%H%M%SZ").replace(tzinfo=timezone.utc).timestamp())


def emit_target(lines, btype: str, target: str, last_ts: int, size_bytes: int, count: int, failed: int):
    lbl = f'type="{esc(btype)}",target="{esc(target)}"'
    lines.append(f"lab_backup_last_success_timestamp_seconds{{{lbl}}} {last_ts}")
    lines.append(f"lab_backup_last_size_bytes{{{lbl}}} {size_bytes}")
    lines.append(f"lab_backup_count{{{lbl}}} {count}")
    lines.append(f"lab_backup_last_failed{{{lbl}}} {failed}")


def scan_completed_dir(root_dir: str, payload_candidates: tuple):
    """Scan a directory containing YYYYMMDDTHHMMSSZ/COMPLETED and optional .partial-* dirs."""
    completed = []
    newest_partial_ts = 0

    for name in os.listdir(root_dir):
        full = os.path.join(root_dir, name)
        if not os.path.isdir(full):
            continue
        m_part = PARTIAL_DIR_RE.match(name)
        if m_part:
            try:
                pts = parse_utc_ts(m_part.group(1))
            except ValueError:
                pts = int(os.path.getmtime(full))
            newest_partial_ts = max(newest_partial_ts, pts)
            continue
        if TS_DIR_RE.match(name):
            marker = os.path.join(full, "COMPLETED")
            if os.path.isfile(marker):
                completed.append((name, full, marker))

    completed.sort(key=lambda item: item[0], reverse=True)
    if not completed:
        failed = 1 if newest_partial_ts > 0 else 0
        return 0, 0, 0, failed

    newest_name, newest_dir, newest_marker = completed[0]
    try:
        last_ts = parse_utc_ts(newest_name)
    except ValueError:
        last_ts = int(os.path.getmtime(newest_marker))

    size = 0
    for fname in payload_candidates:
        fpath = os.path.join(newest_dir, fname)
        if os.path.isfile(fpath):
            size = os.path.getsize(fpath)
            break

    failed = 1 if newest_partial_ts > last_ts else 0
    return last_ts, size, len(completed), failed


def collect_postgres(lines):
    if not os.path.isdir(POSTGRES_ROOT):
        return
    for entry in sorted(os.listdir(POSTGRES_ROOT)):
        if entry.startswith(".") or TS_DIR_RE.match(entry):
            continue
        inst_dir = os.path.join(POSTGRES_ROOT, entry)
        if not os.path.isdir(inst_dir):
            continue
        last_ts, size, count, failed = scan_completed_dir(inst_dir, ("cluster.sql.gz", "cluster.sql"))
        emit_target(lines, "postgres", entry, last_ts, size, count, failed)


def collect_k3s(lines):
    if not os.path.isdir(K3S_ROOT):
        return
    last_ts, size, count, failed = scan_completed_dir(K3S_ROOT, ("etcd-snapshot",))
    if count > 0 or failed > 0:
        emit_target(lines, "k3s", "etcd", last_ts, size, count, failed)


def read_proxmox_guest_name(archive_path: str, kind: str, vmid: str) -> str:
    notes_path = archive_path + ".notes"
    if os.path.isfile(notes_path):
        try:
            text = open(notes_path, encoding="utf-8", errors="ignore").read().strip()
            # Proxmox notes-template: "{{cluster}}, {{guestname}}, {{node}}, {{vmid}}"
            parts = [p.strip() for p in text.split(",")]
            if len(parts) >= 2 and parts[1]:
                return f"{parts[1]} ({vmid})"
        except OSError:
            pass
    prefix = "ct" if kind == "lxc" else "vm"
    return f"{prefix}-{vmid} ({vmid})"


def proxmox_log_failed(log_path: str) -> bool:
    try:
        content = open(log_path, encoding="utf-8", errors="ignore").read()
    except OSError:
        return False
    if "INFO: Finished Backup of" in content:
        return False
    return "ERROR:" in content


def collect_proxmox(lines):
    if not os.path.isdir(PROXMOX_DUMP_DIR):
        return

    grouped = {}
    for fname in os.listdir(PROXMOX_DUMP_DIR):
        m = VZDUMP_RE.match(fname)
        if not m:
            continue
        kind, vmid, ts_key, ext = m.groups()
        full = os.path.join(PROXMOX_DUMP_DIR, fname)
        if not os.path.isfile(full):
            continue
        rec = grouped.setdefault((kind, vmid), {"archives": [], "logs": []})
        if ext == "log":
            rec["logs"].append((ts_key, full))
        else:
            rec["archives"].append((ts_key, full))

    for (kind, vmid), rec in sorted(grouped.items(), key=lambda kv: int(kv[0][1])):
        archives = sorted(rec["archives"], key=lambda x: x[0], reverse=True)
        logs = sorted(rec["logs"], key=lambda x: x[0], reverse=True)

        if archives:
            newest_arch_key, newest_arch_path = archives[0]
            last_ts = int(os.path.getmtime(newest_arch_path))
            size = os.path.getsize(newest_arch_path)
            target = read_proxmox_guest_name(newest_arch_path, kind, vmid)
        else:
            newest_arch_key = ""
            last_ts = 0
            size = 0
            target = read_proxmox_guest_name("", kind, vmid)

        failed = 0
        if logs:
            newest_log_key, newest_log_path = logs[0]
            if newest_log_key >= newest_arch_key and proxmox_log_failed(newest_log_path):
                failed = 1

        emit_target(lines, "proxmox", target, last_ts, size, len(archives), failed)


def collect_proxmox_hosts(lines):
    if not os.path.isdir(PROXMOX_HOST_CONFIGS_ROOT):
        return
    for entry in sorted(os.listdir(PROXMOX_HOST_CONFIGS_ROOT)):
        if entry.startswith("."):
            continue
        host_dir = os.path.join(PROXMOX_HOST_CONFIGS_ROOT, entry)
        if not os.path.isdir(host_dir):
            continue
        last_ts, size, count, failed = scan_completed_dir(host_dir, ("host-etc.tar.gz", "pve-config.db"))
        emit_target(lines, "proxmox-host", entry, last_ts, size, count, failed)


def collect_longhorn(lines):
    for cfg_path in sorted(glob.glob(LONGHORN_VOLUMES_GLOB)):
        try:
            data = json.load(open(cfg_path, encoding="utf-8"))
        except Exception:
            continue

        vol_name = data.get("Name") or os.path.basename(os.path.dirname(cfg_path))
        target = vol_name
        k8s_raw = (data.get("Labels") or {}).get("KubernetesStatus")
        if k8s_raw:
            try:
                k8s = json.loads(k8s_raw)
                ns = k8s.get("namespace")
                pvc = k8s.get("pvcName")
                if ns and pvc:
                    target = f"{ns}/{pvc}"
            except Exception:
                pass

        last_at = data.get("LastBackupAt") or ""
        last_ts = 0
        if last_at:
            try:
                last_ts = int(datetime.fromisoformat(last_at.replace("Z", "+00:00")).timestamp())
            except ValueError:
                last_ts = 0

        backups_dir = os.path.join(os.path.dirname(cfg_path), "backups")
        backup_cfgs = glob.glob(os.path.join(backups_dir, "backup_*.cfg")) if os.path.isdir(backups_dir) else []
        count = len(backup_cfgs)

        size = 0
        last_bname = data.get("LastBackupName") or ""
        if last_bname:
            bcfg_path = os.path.join(backups_dir, f"backup_{last_bname}.cfg")
            if os.path.isfile(bcfg_path):
                try:
                    bdata = json.load(open(bcfg_path, encoding="utf-8"))
                    size = int(bdata.get("Size") or 0)
                except Exception:
                    pass
        if size == 0:
            try:
                size = int(data.get("Size") or 0)
            except ValueError:
                size = 0

        failed = 0 if last_ts > 0 else 1
        emit_target(lines, "longhorn", target, last_ts, size, count, failed)


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    lines = [
        "# HELP lab_backup_last_success_timestamp_seconds Unix timestamp of newest completed backup on Hydra.",
        "# TYPE lab_backup_last_success_timestamp_seconds gauge",
        "# HELP lab_backup_last_size_bytes Size in bytes of newest completed backup on Hydra.",
        "# TYPE lab_backup_last_size_bytes gauge",
        "# HELP lab_backup_count Number of completed backups stored on Hydra for this target.",
        "# TYPE lab_backup_count gauge",
        "# HELP lab_backup_last_failed Whether the latest backup attempt failed or left a newer partial directory (1=failed, 0=ok).",
        "# TYPE lab_backup_last_failed gauge",
        "# HELP lab_backup_collector_timestamp_seconds Unix timestamp of last backup metrics collection on Hydra.",
        "# TYPE lab_backup_collector_timestamp_seconds gauge",
    ]
    collect_postgres(lines)
    collect_proxmox(lines)
    collect_proxmox_hosts(lines)
    collect_longhorn(lines)
    collect_k3s(lines)
    lines.append(f"lab_backup_collector_timestamp_seconds {time.time():.0f}")

    payload = "\n".join(lines) + "\n"
    fd, tmp_path = tempfile.mkstemp(prefix=".backups.", suffix=".prom", dir=OUT_DIR)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(payload)
        os.chmod(tmp_path, 0o644)
        os.replace(tmp_path, OUT_FILE)
    except Exception:
        if os.path.exists(tmp_path):
            os.unlink(tmp_path)
        raise


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(f"homelab-backup-metrics failed: {exc}", file=sys.stderr)
        sys.exit(1)
