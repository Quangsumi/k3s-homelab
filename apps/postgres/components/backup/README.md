# PostgreSQL Automated Backups (K3s → Hydra NAS)

## Prerequisites (Hydra NAS)

1. `K3s nodes` must have `nfs-common` installed and TCP `2049` open to `hydra.lab`.
2. Hydra's OpenMediaVault `postgres-backups` NFS share must list `K3s nodes` (`rw`, `sync,no_subtree_check,no_root_squash`).

## What gets backed up

The script runs `pg_dumpall --clean --if-exists` as the PostgreSQL superuser (`POSTGRES_USER` from `postgres-secrets`), producing a **full cluster logical dump**:
- **All databases** (schemas, tables, indexes, sequences, views, functions, and row data)
- **All global objects** (roles/users, passwords, role memberships, and database-level grants)
- `--clean --if-exists` includes `DROP ... IF EXISTS` statements so the dump can be restored cleanly onto a fresh or existing cluster.

## Backup folder tree on Hydra

Both K3s and Ansible-managed hosts share Hydra's `/export/postgres-backups` export, separated by per-instance subdirectories:

```text
/export/postgres-backups/
├── k3s/                              # Written by this K3s CronJob
│   ├── 20261222T193001Z/             # UTC timestamp of a completed backup
│   │   ├── cluster.sql.gz            # Gzipped full-cluster SQL dump (pg_dumpall)
│   │   ├── postgres-version.txt      # pg_dumpall client version + PostgreSQL server version
│   │   ├── SHA256SUMS                # SHA-256 checksums for cluster.sql.gz & postgres-version.txt
│   │   └── COMPLETED                 # UTC timestamp proving the dump finished cleanly (failed or half-written run is never treated as a valid backup)
│   ├── 20261223T193001Z/
│   │   └── ...
│   └── .partial-20261224T193001Z-xY9k2a/   # Temporary staging dir (renamed on success, deleted on fail and any leftover `.partial-*` > 24h are cleaned up next run)
└── fusion/                           # Written by Ansible systemd timer on Fusion
    └── 20261222T190001Z/
        ├── cluster.sql.gz
        ├── postgres-version.txt
        ├── SHA256SUMS
        └── COMPLETED
```

# Why the Pod's UID matters for Hydra NFS permissions
- NFS does not have its own separate username/password login — instead, with standard `sec=sys`, the NFS server (Hydra) checks regular Linux file permissions against whatever numeric UID the process inside the container runs as.
- On Hydra, `/export/postgres-backups` currently has Linux permissions `drwx--S--- (2700)`, owned by `UID 0 (root)` and `GID 100 (users)`:
    - Owner (UID 0): rwx (allowed)
    - Group (users): --- (denied)
    - Others: --- (denied)
- Because Hydra's export has `no_root_squash`, Hydra trusts a client presenting `UID 0` as `root`.
- If the K3s backup container ran as a non-root UID (like postgres, UID 999), Hydra would reject every write with Permission denied.
- So the pod sets runAsUser: 0 strictly so Hydra accepts the NFS writes — while capabilities.drop: ["ALL"], allowPrivilegeEscalation: false, and readOnlyRootFilesystem: true strip away container root privileges inside the cluster.

## Verify & trigger manually

```sh
# After Argo CD syncs, trigger a one-off test run:
#
kubectl -n postgres create job --from=cronjob/postgres-backup postgres-backup-manual
kubectl -n postgres logs -f job/postgres-backup-manual
```

```sh
# Verify the backup on Hydra:
#
ls -la /export/postgres-backups/k3s/
cd /export/postgres-backups/k3s/<YYYYMMDDTHHMMSSZ>
sha256sum -c SHA256SUMS
gzip -t cluster.sql.gz
```
