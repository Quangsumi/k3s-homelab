# PostgreSQL Automated Backups (K3s → Hydra NAS)

Self-contained Kustomize `Component` that runs a daily `pg_dumpall` `CronJob` in the `postgres` namespace and stores timestamped, checksummed dumps on Hydra (`hydra.lab:/postgres-backups`, subdirectory `k3s/`).

## Files in this component

- [pv.yaml](pv.yaml) & [pvc.yaml](pvc.yaml) — Static NFSv4.2 `PersistentVolume` (`Retain`) and `PersistentVolumeClaim` pointing to `hydra.lab:/postgres-backups`. Note: `storage: 100Gi` is a virtual binding label required by Kubernetes; NFS does **not** reserve or consume disk space on K3s worker nodes.
- [network-policy.yaml](network-policy.yaml) — Allows TCP `5432` ingress from `app: postgres-backup` pods to `app: postgres`.
- [backup-script.sh](backup-script.sh) — Mounted via `configMapGenerator`; runs `pg_dumpall`, verifies `gzip -t`, writes checksums and completion marker, promotes atomically, and enforces retention.
- [cronjob.yaml](cronjob.yaml) — Runs daily at `19:30 UTC` (`02:30 Asia/Bangkok`) using `postgres:18-alpine` and `postgres-secrets`.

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
│   │   └── COMPLETED                 # UTC timestamp proving the dump finished cleanly
│   ├── 20261223T193001Z/
│   │   └── ...
│   └── .partial-20261224T193001Z-xY9k2a/   # Temporary staging dir (deleted on fail, renamed on success)
└── fusion/                           # Written by Ansible systemd timer on Fusion
    └── 20261222T190001Z/
        ├── cluster.sql.gz
        ├── postgres-version.txt
        ├── SHA256SUMS
        └── COMPLETED
```

### Purpose of each file

| Artifact | Purpose |
| --- | --- |
| `cluster.sql.gz` | Compressed full-cluster SQL dump (`pg_dumpall --clean --if-exists`). Verified with `gzip -t` before promotion. |
| `postgres-version.txt` | Records exact `pg_dumpall` and server `SELECT version()` strings so you know which PostgreSQL major/minor version created the dump during disaster recovery. |
| `SHA256SUMS` | SHA-256 hashes of `cluster.sql.gz` and `postgres-version.txt` for verifying integrity (`sha256sum -c SHA256SUMS`) before restoring. |
| `COMPLETED` | Marker written last before atomic `mv`. Retention pruning only counts directories containing `COMPLETED`, so a failed or half-written run is never treated as a valid backup and never pushes out older good backups. |
| `.partial-<ts>-XXXXXX/` | Temporary staging directory on Hydra where the dump is written while in progress. Automatically removed on failure (and any leftover stale `.partial-*` > 24h are cleaned up on the next run). |

## Retention & safety behavior

- **Count-based retention (`RETENTION_COUNT=14`):** Keeps the 14 newest completed backups. Pruning runs **only after** the new backup succeeds, so repeated failures will never delete your last good backups.
- **Mount guard:** Checks `/proc/mounts` to confirm `/backups` is an active `nfs`/`nfs4` mount before writing anything.
- **NFS permissions:** Hydra's `/export/postgres-backups` is mode `2700` owned by `root:users` with `no_root_squash`. The container runs as `UID 0` with `capabilities.drop: ["ALL"]` and a read-only root filesystem so NFS accepts writes while keeping the pod hardened.

## Prerequisites (Hydra NAS)

1. K3s nodes (`whyachi.lab`, `huge.lab`, `minotaur.lab`) must have `nfs-common` installed and TCP `2049` open to `hydra.lab`.
2. Hydra's OpenMediaVault `postgres-backups` NFS share must list `whyachi.lab`, `huge.lab`, and `minotaur.lab` (`rw`, `sync,no_subtree_check,no_root_squash`).

## Verify & trigger manually

Render manifests:

```sh
kubectl kustomize apps/postgres/overlays/shared
```

After Argo CD syncs, trigger a one-off test run:

```sh
kubectl -n postgres create job --from=cronjob/postgres-backup postgres-backup-manual
kubectl -n postgres logs -f job/postgres-backup-manual
```

Verify the backup on Hydra:

```sh
ls -la /export/postgres-backups/k3s/
cd /export/postgres-backups/k3s/<YYYYMMDDTHHMMSSZ>
sha256sum -c SHA256SUMS
gzip -t cluster.sql.gz
```
