# PostgreSQL Host Backups

Configures daily `pg_dumpall` backups via systemd timers on any Linux VM enrolled in the `postgres_backup_hosts` inventory group, targeting Hydra's existing `/export/postgres-backups` OpenMediaVault NFS share (`hydra.lab:/postgres-backups` over NFSv4.2).

Each instance writes into its own subdirectory (`/export/postgres-backups/<subdir>/<YYYYMMDDTHHMMSSZ>/`) using atomic `.partial-*` staging, SHA-256 checksums, a `COMPLETED` marker, and count-based retention (default: keep the newest 14 completed backups). If Node Exporter's textfile collector directory exists (`/var/lib/node_exporter/textfile_collector`), the runner also emits `lab_postgres_backup_*` Prometheus metrics automatically.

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

1. Add the host to `postgres_backup_hosts` in [hosts.yml](../../inventory/hosts.yml):
   ```yaml
   postgres_backup_hosts:
     hosts:
       fusion: {}
       my-new-db-vm: {}
   ```
2. Create `ansible/inventory/host_vars/my-new-db-vm.yml` with one or more entries under `postgres_backup_instances`:
   ```yaml
   ---
   postgres_backup_instances:
     # Docker Compose example:
     - name: myapp-pg
       mode: docker_compose
       compose_dir: /srv/myapp/postgres
       compose_service: postgres
       pg_user: postgres
       subdir: myapp-pg
       schedule: '*-*-* 19:15:00 UTC'
       retention_count: 14
       compress: true

     # Standalone Docker container example:
     # - name: standalone-pg
     #   mode: docker
     #   container_name: postgres
     #   pg_user: postgres

     # Native systemd PostgreSQL example:
     # - name: native-pg
     #   mode: local
     #   pg_user: postgres
     #   pg_run_as_user: postgres
     #   pg_env_file: /etc/homelab-postgres-backup/native-pg.secret.env  # optional
   ```
3. Grant the new host NFS access on Hydra's `postgres-backups` share (and TCP 2049 on OPNsense if on a restricted VLAN).
4. Run `ansible-playbook playbooks/postgres-backup/main.yml --limit my-new-db-vm -e @vault/vault.yml --ask-vault-pass`.

## Backup layout & restore check

Each completed backup on Hydra (`/export/postgres-backups/<subdir>/<YYYYMMDDTHHMMSSZ>/`) contains:
- `cluster.sql.gz` (or `cluster.sql` when `compress: false`)
- `postgres-version.txt`
- `SHA256SUMS`
- `COMPLETED`

Verify integrity before restoring:

```bash
cd /mnt/postgres-backups/fusion/<YYYYMMDDTHHMMSSZ>
sha256sum -c SHA256SUMS
gzip -t cluster.sql.gz
```
