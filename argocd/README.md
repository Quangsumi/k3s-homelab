# Argo CD App-of-Apps

Centralizes all Argo CD `AppProject` and `Application` definitions for this
cluster. Workloads live under `apps/` (`base/` + `overlays/<env>/`), while
cluster singletons stay flat under `infrastructure/` (with extracted Helm
`values.yaml` files).

## Layout

```text
argocd/
├── root-app.yaml          # Bootstrap Application (uses least-privilege project `root`)
├── kustomization.yaml     # Renders projects/ + envs/{shared,homelab,dev}
├── projects/              # AppProject boundaries: root, shared, homelab, dev
└── envs/
    ├── shared/            # Infra + shared services (waves -25 → 0, rbac at 15)
    ├── homelab/           # Family apps in homelab-* namespaces (wave 10)
    └── dev/               # Dev apps in dev-* namespaces (wave 10)
```

## Sync wave order

| Wave | Components |
| --- | --- |
| `-30` | `AppProject`s (`root`, `shared`, `homelab`, `dev`) |
| `-25` | `priority-classes` (must exist before any pods start) |
| `-20` | `dns` (CoreDNS custom) |
| `-15` | `external-secrets` (ESO + ClusterSecretStores), `cert-manager` (cert-manager + trust-manager + PKI + Issuers) |
| `-10` | `kube-vip`, `metallb`, `tailscale`, `traefik`, `longhorn` |
| `-5` | `argocd` (self-managed), `external-services` (`deepsix.lab`, `endgame.lab`) |
| `0` | `postgres`, `monitoring` |
| `10` | `homelab` apps (`kanboard`, `stremio`, `pi-dashboard`) & `dev` apps (`pgadmin`, `postgres-exporter`, `agentgateway`, `normal-ass-note`, `coder`) |
| `15` | `rbac` (ClusterRoleBindings & namespace RoleBindings after all namespaces exist) |

## Bootstrap / adopt existing cluster

1. Seed the least-privilege `root` AppProject and bootstrap Application once:
   ```sh
   kubectl apply -f argocd/projects/root.yaml -f argocd/root-app.yaml
   ```
2. In the Argo CD UI, open `root`, review the diff, and sync with **Prune UNCHECKED** —
   Argo CD adopts existing Applications by name, moves them into `shared`/`homelab`/`dev`,
   and registers `priority-classes`, `dns`, `tailscale`, `traefik`, and `external-services`.
3. Sync **`argocd`** first so the updated RBAC policy (`*/*` for `role:deployer`) is active.
4. Before syncing **`tailscale`**:
   - Ensure Infisical `shared` environment has `/tailscale/OAUTH_CLIENT_ID` and
     `/tailscale/OAUTH_CLIENT_SECRET`.
   - Confirm the live installed `tailscale-operator` chart version matches
     `targetRevision: 1.98.9` (or update it before syncing) and remove any manually
     created `operator-oauth` Secret in `tailscale` once ESO takes ownership.
5. Sync **`priority-classes`** before syncing **`rbac`** (with **Prune UNCHECKED** on
   `rbac` the first time so `PriorityClass` ownership transfers cleanly to `priority-classes`).
