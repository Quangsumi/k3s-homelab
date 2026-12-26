# Argo CD App-of-Apps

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
| `-15` | `external-secrets` (ESO + ClusterSecretStores), `cert-manager` (cert-manager + trust-manager + PKI + Issuers), `cilium` (CNI, BGPv2, Hubble UI) |
| `-10` | `kube-vip`, `traefik`, `longhorn` *(paused/optional: `tailscale`)* |
| `-5` | `argocd` (self-managed), `external-services` (`deepsix.lab`, `endgame.lab`) |
| `0` | `postgres`, `monitoring` |
| `10` | `homelab` apps (`kanboard`, `stremio`, `pi-dashboard`) & `dev` apps (`pgadmin`, `postgres-exporter`, `agentgateway`, `normal-ass-note`, `coder`) |
| `15` | `rbac` (ClusterRoleBindings & namespace RoleBindings after all namespaces exist) |

## Bootstrap / adopt existing cluster

1. Seed the least-privilege `root` AppProject and bootstrap Application once:
   ```sh
   kubectl apply -f argocd/projects/root.yaml -f argocd/root-app.yaml
   ```
2. In Argo CD UI, open `root`, review the diff, and sync with **Prune UNCHECKED** — This creates the 4 `AppProjects (root, shared, homelab, dev)`, adopts all existing apps by name into their new projects, and registers priority-classes, dns, traefik, tailscale, and external-services.
3. Sync **`argocd`** first so the updated RBAC policy (`*/*` for `role:deployer`) is active.
4. Sync **`priority-classes`** before syncing **`rbac`** (with **Prune UNCHECKED** on
   `rbac` the first time so `PriorityClass` ownership transfers cleanly to `priority-classes`).
5. Before syncing **`tailscale`**: Ensure Infisical `shared` environment has `/tailscale/OAUTH_CLIENT_ID` and `/tailscale/OAUTH_CLIENT_SECRET`.
