# PostgreSQL suite

Each app has a namespace-neutral base and a dev overlay. The overlay sets
the namespace, and Argo CD creates it with `CreateNamespace=true`.

| App | Argo CD Application | Dev namespace |
| --- | --- | --- |
| [PostgreSQL](postgres/) | [postgres](postgres/argocd-app.yaml) | `postgres` |
| [pgAdmin](pgadmin/) | [pgadmin](pgadmin/argocd-app.yaml) | `pgadmin` |
| [PostgreSQL exporter](exporter/) | [postgres-exporter](exporter/argocd-app.yaml) | `postgres-exporter` |

PostgreSQL's base contains the StatefulSet, credentials, ClusterIP and a
default-deny ingress policy. Its dev overlay permits the selected dev
workloads, pgAdmin and the exporter. It also configures the existing
Traefik TCP route and the [LAN mTLS component](postgres/components/lan/README.md).
Register the exporter Application separately if you want it deployed.

The previous PostgreSQL source path `apps/postgres` still renders the
database dev overlay. When updating the Argo CD Application manifest,
use `apps/postgres/postgres/overlays/dev`. Future `shared` and `homelab`
overlays can select their own namespaces, workload policies and components.
An additional database instance also needs its own Argo CD Application and
credentials.

## First sync of the split

Review the [pgAdmin data migration](pgadmin/README.md#move-an-existing-pgadmin)
and prepare the [LAN mTLS Secret](postgres/components/lan/README.md) before
syncing. Update the trust bundle distribution so pgAdmin can use Keycloak
in its new namespace.

The old PostgreSQL Application tracked `Namespace/postgres` explicitly.
Disable automated pruning and leave **Prune** unchecked for the first sync.
If the old namespace still appears as a prune candidate, keep pruning
disabled until its old Argo CD tracking has been handled. Pruning the
namespace would also remove the database and its PVCs. Retire the old
pgAdmin resources individually after confirming the new instance works.

## Render for review

```sh
kubectl kustomize apps/postgres/postgres/base
kubectl kustomize apps/postgres/postgres/overlays/dev
kubectl kustomize apps/postgres/pgadmin/overlays/dev
kubectl kustomize apps/postgres/exporter/overlays/dev
```
