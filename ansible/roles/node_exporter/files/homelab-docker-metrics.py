#!/usr/bin/env python3
"""Emit Docker container state, healthcheck, and restart metrics for Node Exporter textfile collector."""

import json
import os
import subprocess
import sys
import tempfile
import time

OUT_DIR = "/var/lib/node_exporter/textfile_collector"
OUT_FILE = os.path.join(OUT_DIR, "docker_containers.prom")

STATES = ("running", "restarting", "exited", "paused", "dead", "created")
HEALTHS = ("healthy", "unhealthy", "starting", "none")


def esc(val: str) -> str:
    return val.replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ")


def collect():
    ids_raw = subprocess.check_output(["docker", "ps", "-aq"], text=True, timeout=15).strip()
    ids = [i for i in ids_raw.splitlines() if i]
    containers = []
    if ids:
        raw = subprocess.check_output(["docker", "inspect", *ids], text=True, timeout=20)
        containers = json.loads(raw)

    lines = [
        "# HELP lab_docker_container_state Current Docker container lifecycle state (1 for active state).",
        "# TYPE lab_docker_container_state gauge",
        "# HELP lab_docker_container_health Current Docker container healthcheck status (healthy/unhealthy/starting/none).",
        "# TYPE lab_docker_container_health gauge",
        "# HELP lab_docker_container_restarts Docker container restart count.",
        "# TYPE lab_docker_container_restarts gauge",
        "# HELP lab_docker_collector_timestamp_seconds Unix timestamp of last successful Docker textfile collection.",
        "# TYPE lab_docker_collector_timestamp_seconds gauge",
    ]

    for c in containers:
        name = c.get("Name", "").lstrip("/") or c.get("Id", "")[:12]
        labels = c.get("Config", {}).get("Labels") or {}
        project = labels.get("com.docker.compose.project", "")
        service = labels.get("com.docker.compose.service", "")
        state_obj = c.get("State") or {}
        status = (state_obj.get("Status") or "unknown").lower()
        health_obj = state_obj.get("Health")
        health = (health_obj.get("Status") if isinstance(health_obj, dict) else "none") or "none"
        health = health.lower()
        restarts = int(c.get("RestartCount") or 0)

        base = f'container="{esc(name)}",project="{esc(project)}",service="{esc(service)}"'
        for s in STATES:
            lines.append(f'lab_docker_container_state{{{base},state="{s}"}} {1 if status == s else 0}')
        for h in HEALTHS:
            lines.append(f'lab_docker_container_health{{{base},health="{h}"}} {1 if health == h else 0}')
        lines.append(f"lab_docker_container_restarts{{{base}}} {restarts}")

    lines.append(f"lab_docker_collector_timestamp_seconds {time.time():.0f}")
    return "\n".join(lines) + "\n"


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    payload = collect()
    fd, tmp_path = tempfile.mkstemp(prefix=".docker_containers.", suffix=".prom", dir=OUT_DIR)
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
        print(f"homelab-docker-metrics failed: {exc}", file=sys.stderr)
        sys.exit(1)
