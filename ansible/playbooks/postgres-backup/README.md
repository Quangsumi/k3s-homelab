# PostgreSQL Automated Backups (Ansible Hosts → Hydra NAS)

## Prerequisites (Hydra NAS & OPNsense)

1. **Hydra (OpenMediaVault):** Add each backup host (e.g. `fusion.lab`) as an NFS client on the `postgres-backups` share (`rw`, `sync,no_subtree_check,no_root_squash`).
2. **OPNsense (Blip):** Allow **TCP `2049`** (NFSv4) from the backup host's VLAN/IP (e.g. Fusion `192.168.70.164` on VLAN 70) to Hydra (`192.168.80.110` on VLAN 80). NFSv4 does not require port 111 or dynamic `mountd` ports.
3. The role automatically installs `nfs-common` and configures an NFSv4.2 systemd automount at `/mnt/postgres-backups`.

## What gets backed up

The runner executes `pg_dumpall --clean --if-exists` as the configured PostgreSQL superuser (`pg_user`), producing a **full cluster logical dump**:
- **All databases** (schemas, tables, indexes, sequences, views, functions, and row data; on Fusion this includes `keycloak`, `infisical`, and `postgres`)
- **All global objects** (roles/users, passwords, role memberships, and database-level grants)
- `--clean --if-exists` includes `DROP ... IF EXISTS` statements so the dump can be restored cleanly onto a fresh or existing cluster.
- On Fusion, `pg_dumpall` runs inside the PostgreSQL container over its local Unix socket (`fusion_restore_admin` has `local trust` in `pg_hba.conf`), so no database password is stored on disk.

## Backup folder tree on Hydra

Both Ansible-managed hosts and K3s share Hydra's `/export/postgres-backups` export, separated by per-instance subdirectories:

```text
/export/postgres-backups/
├── fusion/                           # Written by systemd timer on Fusion (19:00 UTC)
│   ├── 20261222T190001Z/             # UTC timestamp of a completed backup
│   │   ├── cluster.sql.gz            # Gzipped full-cluster SQL dump (pg_dumpall)
│   │   ├── postgres-version.txt      # pg_dumpall client version + PostgreSQL server version
│   │   ├── SHA256SUMS                # SHA-256 checksums for cluster.sql.gz & postgres-version.txt
│   │   └── COMPLETED                 # UTC timestamp proving the dump finished cleanly (failed or half-written run is never treated as a valid backup)
│   ├── 20261223T190001Z/
│   │   └── ...
│   └── .partial-20261224T190001Z-xY9k2a/   # Temporary staging dir (renamed on success, deleted on fail and any leftover `.partial-*` > 24h are cleaned up next run)
└── k3s/                              # Written by K3s CronJob (19:30 UTC)
    └── 20261222T193001Z/
        ├── cluster.sql.gz
        ├── postgres-version.txt
        ├── SHA256SUMS
        └── COMPLETED
```

## How Ansible configures the host

- **Ansible is not a background daemon on the VM** — at 02:00 AM, **systemd** runs `/usr/local/bin/homelab-postgres-backup.sh <name>` directly without Ansible.
- When you run `ansible-playbook`, the `postgres_backup` role combines shared Hydra defaults from [settings.yml](settings.yml) with per-host `postgres_backup_instances` from `inventory/host_vars/<host>.yml` and renders `/etc/homelab-postgres-backup/<name>.env` (via `instance.env.j2`) plus a systemd timer `homelab-postgres-backup-<name>.timer`.
- **Safety guards:** Uses `x-systemd.automount` with `nofail` (boot never hangs if Hydra is offline), verifies `findmnt` reports `nfs*` before writing (never falls back to local root disk), acquires `flock` (no overlap), and keeps the newest `14` completed backups (pruning runs only after the new backup succeeds).
- **Observability (Node Exporter textfile collector):** If `/var/lib/node_exporter/textfile_collector` exists on the host, the script writes `postgres_backup_<name>.prom` so Prometheus automatically scrapes `lab_postgres_backup_*` metrics (last run, last success, exit code, duration, dump size, retained count).

## Adding a new PostgreSQL host

No edits to the role or playbook are needed:

1. Add `<host>: {}` under `postgres_backup_hosts` in [hosts.yml](../../inventory/hosts.yml).
2. Create `ansible/inventory/host_vars/<host>.yml` following [fusion.yml](../../inventory/host_vars/fusion.yml) (includes active `docker_compose` config plus commented `docker` and `local` examples).
3. Allow `<host>` on Hydra's `postgres-backups` NFS share (and TCP `2049` on OPNsense if on a different VLAN).
4. Run the playbook with `--limit <host>`.

## Usage

```bash
cd ansible

# Validate syntax and target hosts
ansible-playbook playbooks/postgres-backup/main.yml --syntax-check
ansible-playbook playbooks/postgres-backup/main.yml --list-hosts

# Dry run
ansible-playbook playbooks/postgres-backup/main.yml -e @vault/vault.yml --ask-vault-pass --check --diff

# Apply (verifies TCP 2049 and NFS mount)
ansible-playbook playbooks/postgres-backup/main.yml -e @vault/vault.yml --ask-vault-pass

# Stage config before firewall/NAS rules are open
ansible-playbook playbooks/postgres-backup/main.yml -e @vault/vault.yml --ask-vault-pass -e postgres_backup_verify_nfs=false
```

## Verify & trigger manually

```sh
# Trigger a one-off backup on a configured host (e.g. fusion):
#
sudo systemctl start homelab-postgres-backup@fusion.service
sudo journalctl -u homelab-postgres-backup@fusion.service -n 50 --no-pager
systemctl list-timers 'homelab-postgres-backup*'
```

```sh
# Verify the backup on Hydra (or /mnt/postgres-backups/fusion/):
#
ls -la /mnt/postgres-backups/fusion/
cd /mnt/postgres-backups/fusion/<YYYYMMDDTHHMMSSZ>
sha256sum -c SHA256SUMS
gzip -t cluster.sql.gz
```
