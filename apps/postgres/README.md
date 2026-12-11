# PostgreSQL

PostgreSQL uses a namespace-neutral `base/`, opt-in `components/`, and
environment `overlays/`. Each overlay sets its own namespace and Argo CD creates
it with `CreateNamespace=true`.

Related apps live in their own directories and namespaces:

| App | Path | Argo CD Application | Namespace |
| --- | --- | --- | --- |
| PostgreSQL | `apps/postgres` | [argocd-app.yaml](argocd-app.yaml) | `postgres` |
| pgAdmin | [apps/pgadmin](../pgadmin/) | [argocd-app.yaml](../pgadmin/argocd-app.yaml) | `pgadmin` |
| PostgreSQL exporter | [apps/postgres-exporter](../postgres-exporter/) | [argocd-app.yaml](../postgres-exporter/argocd-app.yaml) | `postgres-exporter` |

## Layout

- `base/` — StatefulSet, ExternalSecret, ClusterIP Service, and default-deny ingress NetworkPolicy.
- `components/lan/` — Opt-in LAN mTLS exposure (MetalLB LoadBalancer Service, LAN NetworkPolicy, `pg_hba.conf`, and StatefulSet TLS patch). See [LAN mTLS runbook](components/lan/README.md).
- `overlays/dev/` — Sets `namespace: postgres`, enables `components/lan`, adds in-cluster client NetworkPolicies, and keeps the Traefik `IngressRouteTCP` route.

MetalLB IP allocation (`IPAddressPool/postgres-lan` and `L2Advertisement`) lives
in [infrastructure/metallb](../../infrastructure/metallb/) alongside `traefik-lan`.

## Security model

Each application connects with its own database role and controls only its own database:

| Role | Access |
| --- | --- |
| `litellm_user` | Owns and manages only the `litellm` database |
| `normal_ass_note_user` | Owns and manages only the `normal-ass-note` database |
| `coder_user` | Owns and manages only the `coder` database ([setup](../coder/README.md)) |
| `postgres_exporter` | Reads monitoring statistics via `pg_monitor` |
| `quangsumi` | Superuser for administration only |

Revoke `PUBLIC` connect on each database and grant explicitly:

```sql
REVOKE CONNECT ON DATABASE litellm FROM PUBLIC;
GRANT CONNECT ON DATABASE litellm TO litellm_user;
```

## First sync after the split

1. Sync [infrastructure/metallb](../../infrastructure/metallb/) so `IPAddressPool/postgres-lan` is ready.
2. Prepare the `postgres-lan-tls` Secret in namespace `postgres` (see [components/lan/README.md](components/lan/README.md)).
3. Update the `postgres` Argo CD Application source path to `apps/postgres/overlays/dev`.
4. **Disable automated pruning and leave Prune unchecked on the first sync.** The
   old monolithic Application tracked `Namespace/postgres` explicitly; pruning it
   would delete the database and its PVCs. Retire the old `pgadmin` resources in
   `postgres` individually only after confirming the new [pgAdmin](../pgadmin/README.md) works.

## Render locally

```sh
kubectl kustomize apps/postgres/base
kubectl kustomize apps/postgres/overlays/dev
kubectl kustomize apps/pgadmin/overlays/dev
kubectl kustomize apps/postgres-exporter/overlays/dev
```
