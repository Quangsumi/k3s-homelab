# K3s Control-Plane Automated Backups (Ansible → Hydra NAS)

## Prerequisites (Hydra NAS)

1. **Hydra (OpenMediaVault):** The active K3s control plane (`whyachi.lab`) must be listed as an NFS client on the `k3s-backups` share (`rw`, `sync,no_subtree_check,no_root_squash`).
2. K3s VLAN 30 already has TCP `2049` open to Hydra (`192.168.80.110`), and the role installs `nfs-common` and mounts `hydra.lab:/k3s-backups` at `/mnt/k3s-backups`.

## What gets backed up

Every 6 hours (`00:15`, `06:15`, `12:15`, `18:15` UTC), `homelab-k3s-backup.timer` captures everything required for a full K3s embedded-etcd disaster recovery:

- **`etcd-snapshot`** — Fresh on-demand snapshot via `k3s etcd-snapshot save`.
- **`server-token`** — `/var/lib/rancher/k3s/server/token` (required to decrypt/restore cluster secrets).
- **`k3s-config.tar.gz`** — Archive of `/etc/rancher/k3s/` (`config.yaml`, `config.yaml.d/`, `authentication.yaml`, `certs/`, `k3s.yaml`) and `/etc/systemd/system/k3s.service.d/`.
- **`k3s-service.txt`** & **`k3s.service.env`** — Systemd unit file and environment file.
- **`k3s-version.txt`** & **`source-node.txt`** — Exact K3s version and control-plane hostname.
- **Monitoring:** Hydra's `homelab-backup-metrics.py` (`playbooks/node-exporter/main.yml`) automatically scans `/export/k3s-backups/` and reports `lab_backup_*` metrics with `type="k3s", target="etcd"`.

## Backup folder tree on Hydra

```text
/export/k3s-backups/
├── 20261222T121501Z/                  # UTC timestamp of a completed backup (keeps newest 28 = 7 days)
│   ├── etcd-snapshot                  # Embedded etcd snapshot (k3s etcd-snapshot save)
│   ├── server-token                   # K3s cluster server token
│   ├── k3s-config.tar.gz              # /etc/rancher/k3s + /etc/systemd/system/k3s.service.d
│   ├── k3s-service.txt                # /etc/systemd/system/k3s.service
│   ├── k3s.service.env                # /etc/systemd/system/k3s.service.env
│   ├── k3s-version.txt                # k3s --version
│   ├── source-node.txt                # Control-plane hostname (e.g. whyachi)
│   ├── SHA256SUMS                     # SHA-256 checksums for all files above
│   └── COMPLETED                      # Written last before atomic rename
└── .partial-20261222T181501Z-xY9k2a/  # Temporary staging dir (renamed on success, removed on failure)
```

## Switching / adding a control plane

No edits to the role or playbook are needed:

1. Update the host(s) under `k3s_backup_hosts` in [hosts.yml](../../inventory/hosts.yml) (only one active control plane needs to run backups at a time to avoid duplicate snapshots).
2. Update the NFS client on Hydra's `k3s-backups` share to match.
3. Run the playbook.

## Usage

```bash
cd ansible

# Validate syntax and target hosts
ansible-playbook playbooks/k3s-backup/main.yml --syntax-check
ansible-playbook playbooks/k3s-backup/main.yml --list-hosts

# Dry run
ansible-playbook playbooks/k3s-backup/main.yml -e @vault/vault.yml --ask-vault-pass --check --diff

# Apply
ansible-playbook playbooks/k3s-backup/main.yml -e @vault/vault.yml --ask-vault-pass
```

## Verify & trigger manually

```sh
# Trigger a one-off backup on whyachi:
#
sudo systemctl start homelab-k3s-backup.service
sudo journalctl -u homelab-k3s-backup.service -n 50 --no-pager
systemctl list-timers 'homelab-k3s-backup*'
```

```sh
# Verify the backup on Hydra (or /mnt/k3s-backups/):
#
ls -la /mnt/k3s-backups/
cd /mnt/k3s-backups/<YYYYMMDDTHHMMSSZ>
sha256sum -c SHA256SUMS
```
