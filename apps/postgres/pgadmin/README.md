# pgAdmin

The [pgAdmin Argo CD Application](argocd-app.yaml) runs pgAdmin at
`https://pgadmin.lab` in the `pgadmin` namespace. The dev overlay sets
that namespace, and Argo CD creates it. External Secrets creates the
application and OIDC secrets there. The [homelab PKI bundle](../../../pki/)
distributes outbound trust for Keycloak.

## Move an existing pgAdmin

The old `postgres/pgadmin-data` PVC stays in its original namespace.
The new app references a separate `pgadmin/pgadmin-data` PVC. Preserve the
entire pgAdmin data directory if you need to keep existing users, settings
and server registrations.

1. Pause automatic syncing and pruning on the old PostgreSQL Application.
   Verify the pgAdmin data backup and plan a short interruption. Stop the
   old pgAdmin Deployment before copying its data so its SQLite database
   stays consistent.
2. Sync the homelab PKI bundle and register the new pgAdmin Application.
   For a migration, create the destination PVC with a selective sync
   before starting the new Deployment. Restore the old PVC contents into
   the new PVC using your Longhorn backup/restore or offline volume-copy
   workflow. Keep the old PVC until the cutover is verified.
3. During cutover, take the old `postgres/pgadmin` Ingress out of service
   before syncing the new Ingress. Both use `pgadmin.lab`. Sync the new
   Application and make sure the trust ConfigMap and OIDC secrets are
   ready in `pgadmin`.
4. Verify Keycloak login and the restored registrations. If a registration
   used the short host `postgres`, change it to
   `postgres.postgres.svc.cluster.local`. Confirm the database dev overlay
   permits the new pgAdmin namespace.
5. Once verified, retire the old pgAdmin resources individually. Keep the
   PostgreSQL namespace and PVCs. Rollback uses the old pgAdmin deployment,
   Ingress and original PVC with the new Ingress taken out of service.

For a fresh install, the new Application can provision an empty claim.
