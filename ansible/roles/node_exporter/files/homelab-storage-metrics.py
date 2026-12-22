#!/usr/bin/env python3
"""Emit physical drive SMART, ZFS pool, and NFS export metrics for Node Exporter textfile collector."""

from datetime import datetime, timezone
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

OUT_DIR = "/var/lib/node_exporter/textfile_collector"
OUT_FILE = os.path.join(OUT_DIR, "storage_health.prom")
PG_BACKUP_ROOT = "/export/postgres-backups"
TS_DIR_RE = re.compile(r"^(\d{8}T\d{6}Z)$")


def esc(val: str) -> str:
    return str(val).replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ").strip()


def run_cmd(cmd, timeout=15):
    return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)


def collect_smart(lines):
    smartctl = shutil.which("smartctl")
    if not smartctl:
        return
    scan = run_cmd([smartctl, "--scan-open"])
    if scan.returncode not in (0, 2):
        scan = run_cmd([smartctl, "--scan"])
    devices = []
    for line in scan.stdout.splitlines():
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        parts = line.split()
        dev = parts[0]
        dtype = parts[2] if len(parts) >= 3 and parts[1] == "-d" else None
        devices.append((dev, dtype))

    for dev, dtype in devices:
        cmd = [smartctl, "-j", "-H", "-A", "-i"]
        if dtype:
            cmd += ["-d", dtype]
        cmd.append(dev)
        try:
            res = run_cmd(cmd, timeout=20)
            data = json.loads(res.stdout) if res.stdout.strip() else {}
        except Exception:
            continue

        model = data.get("model_name") or data.get("scsi_model_name") or ""
        if not model or "QEMU" in model.upper() or "DVD" in model.upper():
            continue
        smart_status = data.get("smart_status")
        if not isinstance(smart_status, dict) or "passed" not in smart_status:
            continue

        serial = data.get("serial_number") or "unknown"
        passed = 1 if smart_status.get("passed") else 0
        base = f'device="{esc(dev)}",model="{esc(model)}",serial="{esc(serial)}"'
        lines.append(f"lab_smart_device_healthy{{{base}}} {passed}")

        temp = (data.get("temperature") or {}).get("current")
        if isinstance(temp, (int, float)):
            lines.append(f"lab_smart_temperature_celsius{{{base}}} {temp}")

        poh = (data.get("power_on_time") or {}).get("hours")
        if isinstance(poh, (int, float)):
            lines.append(f"lab_smart_power_on_hours{{{base}}} {poh}")

        nvme = data.get("nvme_smart_health_information_log")
        if isinstance(nvme, dict):
            if isinstance(nvme.get("percentage_used"), (int, float)):
                lines.append(f"lab_smart_percentage_used{{{base}}} {nvme['percentage_used']}")
            if isinstance(nvme.get("media_errors"), (int, float)):
                lines.append(f"lab_smart_media_errors{{{base}}} {nvme['media_errors']}")

        ata_table = (data.get("ata_smart_attributes") or {}).get("table") or []
        for attr in ata_table:
            aid = attr.get("id")
            raw = (attr.get("raw") or {}).get("value")
            if not isinstance(raw, (int, float)):
                continue
            if aid == 5:
                lines.append(f"lab_smart_reallocated_sectors{{{base}}} {raw}")
            elif aid == 197:
                lines.append(f"lab_smart_pending_sectors{{{base}}} {raw}")
            elif aid == 198:
                lines.append(f"lab_smart_uncorrectable_sectors{{{base}}} {raw}")


def collect_zfs(lines):
    zpool = shutil.which("zpool")
    if not zpool:
        return
    res = run_cmd([zpool, "list", "-Hp", "-o", "name,size,alloc,free,frag,cap,health"])
    if res.returncode != 0:
        return
    for row in res.stdout.splitlines():
        cols = row.split("\t")
        if len(cols) < 7:
            continue
        pool, size, alloc, free, frag, cap, health = cols[:7]
        healthy = 1 if health.upper() == "ONLINE" else 0
        p = f'pool="{esc(pool)}",state="{esc(health)}"'
        lines.append(f"lab_zfs_pool_health{{{p}}} {healthy}")
        if size.isdigit():
            lines.append(f'lab_zfs_pool_size_bytes{{pool="{esc(pool)}"}} {size}')
        if alloc.isdigit():
            lines.append(f'lab_zfs_pool_allocated_bytes{{pool="{esc(pool)}"}} {alloc}')
        if cap.isdigit():
            lines.append(f'lab_zfs_pool_capacity_percent{{pool="{esc(pool)}"}} {cap}')
        if frag.isdigit():
            lines.append(f'lab_zfs_pool_fragmentation_percent{{pool="{esc(pool)}"}} {frag}')


def collect_nfs(lines):
    exportfs = shutil.which("exportfs")
    if not exportfs:
        return
    res = run_cmd([exportfs, "-s"])
    if res.returncode != 0:
        return
    exports = [l for l in res.stdout.splitlines() if l.strip()]
    lines.append(f"lab_nfs_exports_count {len(exports)}")


def collect_postgres_backups(lines):
    if not os.path.isdir(PG_BACKUP_ROOT):
        return
    for entry in sorted(os.listdir(PG_BACKUP_ROOT)):
        if entry.startswith(".") or TS_DIR_RE.match(entry):
            continue
        inst_dir = os.path.join(PG_BACKUP_ROOT, entry)
        if not os.path.isdir(inst_dir):
            continue

        completed = []
        for name in os.listdir(inst_dir):
            if not TS_DIR_RE.match(name):
                continue
            backup_dir = os.path.join(inst_dir, name)
            completed_marker = os.path.join(backup_dir, "COMPLETED")
            if os.path.isdir(backup_dir) and os.path.isfile(completed_marker):
                completed.append((name, backup_dir, completed_marker))

        completed.sort(key=lambda item: item[0], reverse=True)
        label = f'instance="{esc(entry)}"'
        lines.append(f"lab_postgres_backup_count{{{label}}} {len(completed)}")

        if not completed:
            lines.append(f"lab_postgres_backup_last_success_timestamp_seconds{{{label}}} 0")
            lines.append(f"lab_postgres_backup_last_size_bytes{{{label}}} 0")
            continue

        newest_name, newest_dir, newest_marker = completed[0]
        try:
            ts = int(datetime.strptime(newest_name, "%Y%m%dT%H%M%SZ").replace(tzinfo=timezone.utc).timestamp())
        except ValueError:
            ts = int(os.path.getmtime(newest_marker))

        size = 0
        for fname in ("cluster.sql.gz", "cluster.sql"):
            fpath = os.path.join(newest_dir, fname)
            if os.path.isfile(fpath):
                size = os.path.getsize(fpath)
                break

        lines.append(f"lab_postgres_backup_last_success_timestamp_seconds{{{label}}} {ts}")
        lines.append(f"lab_postgres_backup_last_size_bytes{{{label}}} {size}")


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    lines = [
        "# HELP lab_smart_device_healthy Physical drive SMART overall health assessment (1=PASSED, 0=FAILED).",
        "# TYPE lab_smart_device_healthy gauge",
        "# HELP lab_smart_temperature_celsius Physical drive temperature in Celsius.",
        "# TYPE lab_smart_temperature_celsius gauge",
        "# HELP lab_smart_power_on_hours Physical drive power-on hours.",
        "# TYPE lab_smart_power_on_hours gauge",
        "# HELP lab_smart_percentage_used NVMe drive estimated percentage of life used.",
        "# TYPE lab_smart_percentage_used gauge",
        "# HELP lab_smart_media_errors NVMe media and data integrity error count.",
        "# TYPE lab_smart_media_errors gauge",
        "# HELP lab_smart_reallocated_sectors ATA SMART reallocated sector count (ID 5).",
        "# TYPE lab_smart_reallocated_sectors gauge",
        "# HELP lab_smart_pending_sectors ATA SMART current pending sector count (ID 197).",
        "# TYPE lab_smart_pending_sectors gauge",
        "# HELP lab_smart_uncorrectable_sectors ATA SMART offline uncorrectable sector count (ID 198).",
        "# TYPE lab_smart_uncorrectable_sectors gauge",
        "# HELP lab_zfs_pool_health ZFS pool health status (1=ONLINE, 0=DEGRADED/FAULTED).",
        "# TYPE lab_zfs_pool_health gauge",
        "# HELP lab_zfs_pool_size_bytes ZFS pool total capacity in bytes.",
        "# TYPE lab_zfs_pool_size_bytes gauge",
        "# HELP lab_zfs_pool_allocated_bytes ZFS pool allocated bytes.",
        "# TYPE lab_zfs_pool_allocated_bytes gauge",
        "# HELP lab_zfs_pool_capacity_percent ZFS pool capacity percentage used.",
        "# TYPE lab_zfs_pool_capacity_percent gauge",
        "# HELP lab_zfs_pool_fragmentation_percent ZFS pool fragmentation percentage.",
        "# TYPE lab_zfs_pool_fragmentation_percent gauge",
        "# HELP lab_nfs_exports_count Number of active NFS export rules from exportfs -s.",
        "# TYPE lab_nfs_exports_count gauge",
        "# HELP lab_postgres_backup_last_success_timestamp_seconds Unix timestamp of newest completed PostgreSQL backup on Hydra.",
        "# TYPE lab_postgres_backup_last_success_timestamp_seconds gauge",
        "# HELP lab_postgres_backup_last_size_bytes Size in bytes of newest completed PostgreSQL dump on Hydra.",
        "# TYPE lab_postgres_backup_last_size_bytes gauge",
        "# HELP lab_postgres_backup_count Number of completed PostgreSQL backups stored on Hydra for an instance.",
        "# TYPE lab_postgres_backup_count gauge",
        "# HELP lab_storage_collector_timestamp_seconds Unix timestamp of last storage metrics collection.",
        "# TYPE lab_storage_collector_timestamp_seconds gauge",
    ]
    collect_smart(lines)
    collect_zfs(lines)
    collect_nfs(lines)
    collect_postgres_backups(lines)
    lines.append(f"lab_storage_collector_timestamp_seconds {time.time():.0f}")

    payload = "\n".join(lines) + "\n"
    fd, tmp_path = tempfile.mkstemp(prefix=".storage_health.", suffix=".prom", dir=OUT_DIR)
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
        print(f"homelab-storage-metrics failed: {exc}", file=sys.stderr)
        sys.exit(1)
