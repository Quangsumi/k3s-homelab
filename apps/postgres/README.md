# PostgreSQL stack

One Argo CD application deploys the stack to the `postgres` namespace.

| Directory | Contents |
| --- | --- |
| [base/postgres](base/postgres/) | StatefulSet, credentials, services and database access policy |
| [base/pgadmin](base/pgadmin/) | pgAdmin deployment, ingress, OIDC configuration and access policy |
| [base/postgres-exporter](base/postgres-exporter/) | Optional exporter deployment and scraper access policy |
| [components/lan](components/lan/) | MetalLB endpoint, LAN access rules and PostgreSQL mTLS |
| [overlays/internal](overlays/internal/) | Default deployment using the base |
| [overlays/lan](overlays/lan/) | Base with the LAN component enabled |

The [Application manifest](argocd-app.yaml) selects the internal overlay.
The previous source path `apps/postgres` also renders that overlay so an
existing Application can continue using its old path during migration.
To enable the LAN endpoint after review, follow the
[LAN mTLS setup](components/lan/README.md) and switch the existing
Application to `apps/postgres/overlays/lan`.

## Namespace migration

Argo CD creates the destination namespace with `CreateNamespace=true`.
The base still renders namespaced resources into `postgres`. For a direct
Kustomize deployment, the namespace must already exist.

The previous revision tracked `Namespace/postgres` explicitly. Before
the first sync of this revision, confirm automated pruning is disabled on
the live Application. Review the Argo CD diff and sync with **Prune**
unchecked. If the old namespace still appears as a prune candidate later,
leave pruning disabled until its old Argo CD tracking has been handled.
Pruning that namespace would also remove its workloads and PVCs.

## Render for review

```sh
kubectl kustomize apps/postgres/overlays/internal
kubectl kustomize apps/postgres/overlays/lan
```
