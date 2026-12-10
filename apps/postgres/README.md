# PostgreSQL stack

One Argo CD application deploys this stack to the `postgres` namespace.

| Directory | Contents |
| --- | --- |
| [base](base/) | PostgreSQL StatefulSet, credentials, ClusterIP and access policy for existing K3s workloads |
| [components/pgadmin](components/pgadmin/) | pgAdmin, OIDC, Ingress and its PostgreSQL access |
| [components/postgres-exporter](components/postgres-exporter/) | Exporter, metrics Service, credentials and access policies |
| [components/lan](components/lan/) | MetalLB endpoint and PostgreSQL mTLS, enabled together |
| [overlays/dev](overlays/dev/) | Base, pgAdmin and the existing dev Traefik TCP route |
| [overlays/dev-lan](overlays/dev-lan/) | Dev with the LAN component enabled |

The [Application manifest](argocd-app.yaml) selects `overlays/dev`.
The previous source path `apps/postgres` also renders dev during migration.
The exporter can be selected by adding its component to an overlay.
A future family or homelab overlay can start from `../../base` and choose
its own components.

To enable the LAN endpoint after review, follow the
[LAN mTLS setup](components/lan/README.md) and switch the existing
Application to `apps/postgres/overlays/dev-lan`.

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
kubectl kustomize apps/postgres/base
kubectl kustomize apps/postgres/overlays/dev
kubectl kustomize apps/postgres/overlays/dev-lan
```
