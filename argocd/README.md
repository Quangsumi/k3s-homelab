# Argo CD App-of-Apps

Centralizes all Argo CD `AppProject` and `Application` definitions for this
cluster. Workloads live under `apps/` (`base/` + `overlays/<env>/`), while
cluster singletons stay flat under `infrastructure/` (with extracted Helm
`values.yaml` files).

## Layout

```text
argocd/
├── root-app.yaml          # Bootstrap Application (apply once manually)
├── kustomization.yaml     # Renders projects/ + envs/{shared,homelab,dev}
├── projects/              # AppProject boundaries: shared, homelab, dev
└── envs/
    ├── shared/            # Infra + shared services (waves -20 → 0)
    ├── homelab/           # Family apps in homelab-* namespaces (wave 10)
    └── dev/               # Dev apps in dev-* namespaces (wave 10)
```

## Sync wave order

| Wave | Components |
| --- | --- |
| `-30` | `AppProject`s (`shared`, `homelab`, `dev`) |
| `-20` | `rbac` (PriorityClasses & RoleBindings), `dns` (CoreDNS custom) |
| `-15` | `external-secrets` (ESO + ClusterSecretStores), `cert-manager` (cert-manager + trust-manager + PKI + Issuers) |
| `-10` | `kube-vip`, `metallb`, `traefik`, `longhorn` |
| `-5` | `argocd` (self-managed), `external-services` (`deepsix.lab`, `endgame.lab`) |
| `0` | `postgres`, `monitoring` |
| `10` | `homelab` apps (`kanboard`, `stremio`, `pi-dashboard`) & `dev` apps (`pgadmin`, `postgres-exporter`, `agentgateway`, `normal-ass-note`, `coder`) |

## Bootstrap / adopt existing cluster

1. Apply the `root` Application once:
   ```sh
   kubectl apply -f argocd/root-app.yaml
   ```
2. In the Argo CD UI, open the `root` Application and review the diff before
   syncing.
3. Sync `root` with **Prune UNCHECKED** — Argo CD adopts all existing
   Applications by name, moves them into their new `AppProject`s (`shared`,
   `homelab`, `dev`), and registers the newly tracked infra apps (`dns`,
   `traefik`, `external-services`).
4. Sync `argocd` first so the updated RBAC policy (`*/*` for `role:deployer`) is
   active across all three projects.
5. `infrastructure/tailscale` remains managed outside Argo CD until its OAuth
   credentials are wired through ESO.
