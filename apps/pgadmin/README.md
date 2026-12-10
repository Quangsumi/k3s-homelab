# pgAdmin

The [pgAdmin Argo CD Application](argocd-app.yaml) manages
`https://pgadmin.lab` independently of [PostgreSQL](../postgres/).
It uses the existing `postgres` namespace so it can keep its
`pgadmin-data` PVC, OIDC secrets and trust configuration.

## Hand off the existing deployment

1. Disable automated pruning on the existing PostgreSQL Application before
   it sees the split. Keep **Prune** unchecked during the handoff.
2. Once the reviewed revision is available, register
   `apps/pgadmin/argocd-app.yaml` and sync the new `pgadmin` Application
   against the existing namespace. The app should adopt the existing
   Deployment, PVC, Ingress and other pgAdmin resources in place.
3. Confirm Argo CD shows `PersistentVolumeClaim/postgres/pgadmin-data`
   under the new Application and verify `https://pgadmin.lab` and Keycloak
   sign-in. Then review and sync the PostgreSQL Application with pruning
   still off. Follow its [namespace migration notes](../postgres/README.md#namespace-migration)
   before enabling pruning again.

For a fresh install, make sure `postgres` exists first. The PostgreSQL
Application creates that namespace with `CreateNamespace=true`.

Render the pgAdmin resources for review with
`kubectl kustomize apps/pgadmin`.
