# Node Exporter

Installs and configures `prometheus-node-exporter` via systemd across `linux_vms`, `proxmox_hosts`, and `pi_hosts`.

## Textfile Collector

- **Where:** Configured in [defaults/main.yml](../../roles/node_exporter/defaults/main.yml) and [listen.conf.j2](../../roles/node_exporter/templates/listen.conf.j2). Installed on every host in `linux_vms`, `proxmox_hosts`, and `pi_hosts` at `/var/lib/node_exporter/textfile_collector` (`node_exporter_textfile_enabled: true`).
- **Currently used by:**
  - `homelab-docker-metrics` (C# NativeAOT binary from `tools/homelab-docker-metrics/`, installed via GitHub Releases) → `docker_containers.prom` on `tantrum`, `fusion`, `rpivn` (Docker container state/health).
  - `homelab-storage-metrics.py` → `storage_health.prom` on `hydra`, `endgame`, `deepsix` (SMART, ZFS, NFS exports).
  - `homelab-backup-metrics.py` → `backups.prom` on `hydra` (PostgreSQL, Proxmox VMs & host configs, Longhorn, and K3s backup age, size, count, and failure status).
- **Why:** Lets host scripts drop custom metrics as `.prom` files so Tantrum's Prometheus scrapes them on `:9100/metrics` without running extra exporters.

## Usage

```bash
cd ansible
ansible-playbook playbooks/node-exporter/main.yml --syntax-check
ansible-playbook playbooks/node-exporter/main.yml -e @vault/vault.yml --ask-vault-pass
```
