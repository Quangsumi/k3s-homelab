# PostgreSQL stack

One Argo CD application deploys this stack to the `postgres` namespace.

| Directory | Contents |
| --- | --- |
| [base](base/) | PostgreSQL StatefulSet, credentials, ClusterIP and access policy for existing K3s workloads |
| [components/postgres-exporter](components/postgres-exporter/) | Exporter, metrics Service, credentials and access policies |
| [components/lan](components/lan/) | MetalLB endpoint and PostgreSQL mTLS, enabled together |
| [overlays/dev](overlays/dev/) | Base, LAN mTLS and the existing dev Traefik TCP route |

The [Application manifest](argocd-app.yaml) selects `overlays/dev`.
The previous source path `apps/postgres` also renders dev during migration.
The exporter can be selected by adding its component to an overlay.
A future family or homelab overlay can start from `../../base` and choose
its own components.

[pgAdmin](../pgadmin/) is managed by its own Argo CD Application in the
same namespace. Follow its [handoff steps](../pgadmin/README.md#hand-off-the-existing-deployment)
before syncing the PostgreSQL split.

Before syncing this revision, follow the
[LAN mTLS setup](components/lan/README.md). Both Application paths
now include the LAN resources and require the TLS Secret on the first sync.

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
```
