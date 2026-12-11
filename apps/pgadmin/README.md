# pgAdmin

Runs pgAdmin at `https://pgadmin.lab` in the `pgadmin` namespace via its own
[Argo CD Application](argocd-app.yaml). External Secrets provisions the
application and OIDC secrets, and the [homelab PKI bundle](../../pki/)
distributes outbound trust for Keycloak.

## Move an existing pgAdmin from `postgres`

The old `postgres/pgadmin-data` PVC stays in the `postgres` namespace, while the
new app uses `pgadmin/pgadmin-data`. Preserve the entire data directory to keep
existing users, settings, and server registrations.

1. Pause auto-sync and pruning on the old `postgres` Application. Verify your
   backup and scale down the old pgAdmin Deployment so its SQLite DB is quiescent.
2. Sync the homelab PKI bundle (`pki/`) so `homelab-outbound-trust` is created
   in `pgadmin`, then register the new `pgadmin` Application.
3. Selectively sync the `pgadmin-data` PVC first and restore the old volume data
   (via Longhorn backup/restore or offline copy). Keep the old PVC until verified.
4. Remove the old `postgres/pgadmin` Ingress (both use `pgadmin.lab`), then sync
   the full `pgadmin` Application.
5. Verify Keycloak login and server registrations. Update any registration using
   short hostname `postgres` to `postgres.postgres.svc.cluster.local`.
6. Retire the old pgAdmin resources in `postgres` individually once verified.
   Keep the `postgres` namespace, StatefulSet, and database PVCs intact.

For a fresh install, simply register and sync the Application.
