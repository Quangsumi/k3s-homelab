# pgAdmin

Runs pgAdmin at `https://pgadmin.lab` in the `dev-pgadmin` namespace via its
own [Argo CD Application](../../argocd/envs/dev/pgadmin.yaml). External Secrets
provisions the application and OIDC secrets, and the
[homelab PKI bundle](../../pki/) distributes outbound trust for Keycloak.

## Migrate from `postgres` to `dev-pgadmin` (retain & rebind existing PV)

Because `PersistentVolume` (PV) is cluster-scoped while `PersistentVolumeClaim`
(PVC) is namespace-scoped, you can reattach the existing Longhorn PV directly to
`dev-pgadmin/pgadmin-data` without copying data:

1. **Pause auto-sync & pruning** on the old `postgres` Argo CD Application.
2. **Take a Longhorn backup/snapshot** of the `pgadmin-data` volume as a safety net.
3. **Stop the old pgAdmin pod** so its SQLite database is cleanly closed:
   ```sh
   kubectl -n postgres scale deployment/pgadmin --replicas=0
   kubectl -n postgres wait --for=delete pod -l app=pgadmin --timeout=60s
   ```
4. **Set the PV reclaim policy to `Retain`** before touching the old PVC:
   ```sh
   PV=$(kubectl -n postgres get pvc pgadmin-data -o jsonpath='{.spec.volumeName}')
   kubectl patch pv "$PV" -p '{"spec":{"persistentVolumeReclaimPolicy":"Retain"}}'
   kubectl get pv "$PV"   # confirm RECLAIM POLICY is Retain
   ```
5. **Remove the old Ingress & old PVC** (the PV becomes `Released`, data stays intact):
   ```sh
   kubectl -n postgres delete ingress pgadmin
   kubectl -n postgres delete pvc pgadmin-data
   ```
6. **Pre-bind the PV exclusively to `dev-pgadmin/pgadmin-data`:**
   ```sh
   kubectl patch pv "$PV" --type=merge \
     -p '{"spec":{"claimRef":{"namespace":"dev-pgadmin","name":"pgadmin-data","uid":null,"resourceVersion":null}}}'
   kubectl get pv "$PV"   # confirm STATUS is Available
   ```
7. **Sync `pki/`** so `homelab-outbound-trust` is created in `dev-pgadmin`, then
   apply and sync [pgadmin.yaml](../../argocd/envs/dev/pgadmin.yaml). Verify `kubectl -n dev-pgadmin get pvc pgadmin-data`
   is `Bound` to the same `$PV`.
8. **Verify** `https://pgadmin.lab`, Keycloak login, and server registrations
   (update any registration using short host `postgres` to
   `postgres.postgres.svc.cluster.local`).
9. **Clean up** leftover old pgAdmin resources in `postgres` (`deployment/pgadmin`,
   `service/pgadmin`, `externalsecret/pgadmin-credentials`,
   `externalsecret/pgadmin-oidc`, `configmap/pgadmin-config-*`). Keep `Retain`
   on the PV or switch back to `Delete` if desired.
