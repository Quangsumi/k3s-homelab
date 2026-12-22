# PostgreSQL Host Backups

Configures daily `pg_dumpall` backups via systemd timers on any Linux VM enrolled in the `postgres_backup_hosts` inventory group, targeting Hydra's existing `/export/postgres-backups` OpenMediaVault NFS share (`hydra.lab:/postgres-backups` over NFSv4.2).

## How the pieces fit together

1. **Git source of truth (Ansible YAML):**
   - [settings.yml](settings.yml) holds shared lab defaults (Hydra server, NFS export, default schedule & retention).
   - `ansible/inventory/host_vars/<host>.yml` (e.g. [fusion.yml](../../inventory/host_vars/fusion.yml)) lists the PostgreSQL instance(s) on that host.
2. **Generated host config (`instance.env.j2`):**
   - Ansible only runs when you invoke `ansible-playbook`; at 02:00 AM, **systemd** runs the backup without Ansible.
   - The role renders one small config file `/etc/homelab-postgres-backup/<name>.env` per instance so the single generic script `/usr/local/bin/homelab-postgres-backup.sh` works unchanged across every host and instance.
3. **Runtime output:**
   - Writes `/export/postgres-backups/<subdir>/<YYYYMMDDTHHMMSSZ>/` containing `cluster.sql.gz`, `postgres-version.txt`, `SHA256SUMS`, and `COMPLETED` (using atomic `.partial-*` staging and keeping the newest 14 completed backups).
   - If Node Exporter's textfile collector directory exists (`/var/lib/node_exporter/textfile_collector`), writes `postgres_backup_<name>.prom` so Prometheus scrapes `lab_postgres_backup_*` metrics automatically.

## Prerequisites (Hydra + OPNsense)

1. **Hydra (OpenMediaVault):** Add each backup host (e.g. `fusion.lab`) as an NFS client on the existing `postgres-backups` share (`rw`, `sync,no_subtree_check,no_root_squash`).
2. **OPNsense (Blip):** Allow **TCP 2049** (NFSv4) from the backup host's VLAN/IP (e.g. Fusion `192.168.70.164` on VLAN 70) to Hydra (`192.168.80.110` on VLAN 80). NFSv4 does not require port 111 or dynamic `mountd` ports.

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

# Stage config before firewall/NAS export changes are ready
ansible-playbook playbooks/postgres-backup/main.yml -e @vault/vault.yml --ask-vault-pass -e postgres_backup_verify_nfs=false
```

Trigger a manual backup immediately on a configured host (e.g. `fusion`):

```bash
sudo systemctl start homelab-postgres-backup@fusion.service
sudo journalctl -u homelab-postgres-backup@fusion.service -n 50 --no-pager
```

## Adding a new PostgreSQL host (pluggable)

No edits to the role or playbook are needed:

1. Add `<host>: {}` under `postgres_backup_hosts` in [hosts.yml](../../inventory/hosts.yml).
2. Copy [example-postgres-host.yml.example](../../inventory/host_vars/example-postgres-host.yml.example) to `ansible/inventory/host_vars/<host>.yml` and fill in your instance(s) (all supported modes — `docker_compose`, `docker`, and `local` — are documented in that single file).
3. Grant the new host NFS access on Hydra's `postgres-backups` share (and TCP 2049 on OPNsense if on a restricted VLAN).
4. Run `ansible-playbook playbooks/postgres-backup/main.yml --limit <host> -e @vault/vault.yml --ask-vault-pass`.

## Verify a backup before restoring

```bash
cd /mnt/postgres-backups/fusion/<YYYYMMDDTHHMMSSZ>
sha256sum -c SHA256SUMS
gzip -t cluster.sql.gz
```
