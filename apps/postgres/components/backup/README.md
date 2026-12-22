# PostgreSQL Automated Backups (K3s → Hydra NAS)

Self-contained Kustomize `Component` that runs a daily `pg_dumpall` `CronJob` in the `postgres` namespace and stores timestamped, checksummed dumps on Hydra (`hydra.lab:/postgres-backups`, subdirectory `k3s/`).

- [pv.yaml](pv.yaml) & [pvc.yaml](pvc.yaml) — Static NFSv4.2 `PersistentVolume` (`Retain`) and `PersistentVolumeClaim` pointing to `hydra.lab:/postgres-backups`.
- [network-policy.yaml](network-policy.yaml) — Allows TCP `5432` ingress from `app: postgres-backup` pods to `app: postgres`.
- [backup-script.sh](backup-script.sh) — Mounted via `configMapGenerator`; verifies the NFS mount, stages dumps in `.partial-*`, verifies `gzip -t`, writes `postgres-version.txt`, `SHA256SUMS`, and `COMPLETED`, atomically renames into `<YYYYMMDDTHHMMSSZ>/`, and prunes beyond 14 completed backups.
- [cronjob.yaml](cronjob.yaml) — Runs daily at `19:30 UTC` (`02:30 Asia/Bangkok`) using `postgres:18-alpine` and `postgres-secrets`.

## Prerequisites (Hydra NAS)

1. All K3s nodes (`whyachi.lab`, `huge.lab`, `minotaur.lab`) already have `nfs-common` installed and can reach `hydra.lab:2049` (VLAN 30 → VLAN 80).
2. Add the active K3s nodes (`whyachi.lab`, `huge.lab`, `minotaur.lab`) as NFS clients on Hydra's existing OpenMediaVault `postgres-backups` share (`rw`, `sync,no_subtree_check,no_root_squash`).

## Verify & trigger manually

Render manifests:

```sh
kubectl kustomize apps/postgres/overlays/shared
```

After Argo CD syncs (and Hydra's NFS export includes the K3s nodes), trigger a one-off test run:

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
