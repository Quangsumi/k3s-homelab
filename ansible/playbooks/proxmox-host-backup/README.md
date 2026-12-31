# Proxmox VE Host Config Backups (Ansible → Hydra NAS)

## Prerequisites

- Proxmox hosts (`proxmox_hosts`: `endgame`, `deepsix`) already mount Hydra's `proxmox-backups` NFS share at `/mnt/pve/real-nas` (`rw`, `no_root_squash`). No extra firewall or Hydra NFS changes are required.

## What gets backed up

Daily at `18:45 UTC` (`01:45 Asia/Bangkok`, keeping newest 14 copies per host), `homelab-proxmox-host-backup.timer` backs up each host's configuration into `/mnt/pve/real-nas/host-configs/<host>/`:

- **`pve-config.db`** — Consistent SQLite backup of `/var/lib/pve-cluster/config.db` (cluster VM/CT configs, storage, backup jobs, replication, HA, Corosync, users, ACME certs).
- **`host-etc.tar.gz`** — Host-local & cluster files: `/etc/pve`, `/etc/network/interfaces` (+ `interfaces.d`), `/etc/hosts`, `/etc/hostname`, `/etc/resolv.conf`, `/etc/fstab`, `/etc/corosync`, `/etc/modprobe.d`, `/etc/udev/rules.d`, and `/root/.ssh`.
- **`system-info.txt`** — `pveversion -v`, `zpool list`, `zpool status`, and `lsblk` for rebuild reference.
- **`host-name.txt`**, **`SHA256SUMS`**, **`COMPLETED`** — Hostname, integrity checksums, and completion marker.
- **Monitoring:** Hydra's `homelab-backup-metrics.py` (`playbooks/node-exporter/main.yml`) scans `/export/proxmox-backups/host-configs/*/` and reports `lab_backup_*` metrics with `type="proxmox-host", target="<host>"`.

## Backup folder tree on Hydra

```text
/export/proxmox-backups/
├── dump/                             # VM/CT vzdump backups (managed by Proxmox)
└── host-configs/                     # Host & cluster configs (managed by this playbook)
    ├── endgame/
    │   └── 20261231T184501Z/
    │       ├── pve-config.db
    │       ├── host-etc.tar.gz
    │       ├── system-info.txt
    │       ├── host-name.txt
    │       ├── SHA256SUMS
    │       └── COMPLETED
    └── deepsix/
        └── 20261231T184501Z/
            └── ...
```

## Adding a new Proxmox host

Add the node under `proxmox_hosts` in [hosts.yml](../../inventory/hosts.yml) and run the playbook — no edits to the role or playbook are needed.

## Usage

```bash
cd ansible

# Validate syntax and target hosts
ansible-playbook playbooks/proxmox-host-backup/main.yml --syntax-check
ansible-playbook playbooks/proxmox-host-backup/main.yml --list-hosts

# Dry run
ansible-playbook playbooks/proxmox-host-backup/main.yml --check --diff

# Apply
ansible-playbook playbooks/proxmox-host-backup/main.yml
```

## Verify & trigger manually

```sh
# Trigger a one-off backup on a Proxmox host:
#
systemctl start homelab-proxmox-host-backup.service
journalctl -u homelab-proxmox-host-backup.service -n 30 --no-pager
systemctl list-timers 'homelab-proxmox-host-backup*'
```

```sh
# Verify on Hydra (or /mnt/pve/real-nas/host-configs/<host>/):
#
cd /mnt/pve/real-nas/host-configs/endgame/<YYYYMMDDTHHMMSSZ>
sha256sum -c SHA256SUMS
gzip -t host-etc.tar.gz
```
