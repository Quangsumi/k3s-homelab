# PostgreSQL

PostgreSQL uses a generic, namespace-neutral `base/`, reusable opt-in
`components/`, and environment `overlays/`. Environment-specific values
(`namespace`, `priorityClassName`, MetalLB pool/source ranges, `pg_hba.conf`,
and client NetworkPolicies) are patched or supplied by each overlay.

The `shared` environment uses the plain namespace `postgres` (no prefix/suffix).
Future `dev` and `homelab` overlays can use `dev-` and `homelab-` prefixes.

| App | Path | Environment | Argo CD Application | Namespace |
| --- | --- | --- | --- | --- |
| PostgreSQL | `apps/postgres` | `shared` | [argocd-app.yaml](argocd-app.yaml) | `postgres` |
| pgAdmin | [apps/pgadmin](../pgadmin/) | `dev` | [argocd-app.yaml](../pgadmin/argocd-app.yaml) | `pgadmin` |
| PostgreSQL exporter | [apps/postgres-exporter](../postgres-exporter/) | `dev` | [argocd-app.yaml](../postgres-exporter/argocd-app.yaml) | `postgres-exporter` |

## Layout

- `base/` — Generic StatefulSet, ExternalSecret, ClusterIP Service, and default-deny ingress NetworkPolicy.
- `components/lan/` — Generic opt-in LAN mTLS plumbing (LoadBalancer Service skeleton + StatefulSet TLS/HBA patch). See [LAN mTLS runbook](components/lan/README.md).
- `overlays/shared/` — Sets `namespace: postgres`, enables `components/lan`, patches `priorityClassName` and MetalLB pool/source ranges, supplies `pg_hba.conf`, adds client/LAN NetworkPolicies, and keeps the Traefik `IngressRouteTCP` route.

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
3. Update the `postgres` Argo CD Application source path to `apps/postgres/overlays/shared`.
4. **Disable automated pruning and leave Prune unchecked on the first sync.** The
   old monolithic Application tracked `Namespace/postgres` explicitly; pruning it
   would delete the database and its PVCs. Retire the old `pgadmin` resources in
   `postgres` individually only after confirming the new [pgAdmin](../pgadmin/README.md) works.

## Render locally

```sh
kubectl kustomize apps/postgres/base
kubectl kustomize apps/postgres/overlays/shared
kubectl kustomize apps/pgadmin/overlays/dev
kubectl kustomize apps/postgres-exporter/overlays/dev
```
