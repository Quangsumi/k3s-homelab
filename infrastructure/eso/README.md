# External Secrets Operator (Infisical)

## Environment-scoped ClusterSecretStores

Each environment has its own Infisical environment, its own Machine Identity
(Universal Auth Secret in `external-secrets`), and namespace isolation via
`spec.conditions`:

| ClusterSecretStore | Infisical env | Auth Secret | Allowed namespaces |
| --- | --- | --- | --- |
| `infisical-shared` | `shared` | `infisical-universal-auth-shared` | Explicit shared/infra allowlist (`postgres`, `argocd`, `cert-manager`, `external-secrets`, `kube-system`, `longhorn-system`, `metallb-system`, `monitoring`, `tailscale`) |
| `infisical-dev` | `dev` | `infisical-universal-auth-dev` | `^dev-` |
| `infisical-homelab` | `homelab` | `infisical-universal-auth-homelab` | `^homelab-` |
| `infisical` *(legacy)* | `dev` | `infisical-universal-auth` | Unrestricted — remove once all apps migrate |

Inside each Infisical environment, every namespace uses its own folder path
matching its namespace name (`/<namespace>/<KEY>`), e.g.:
- `shared`: `/postgres/POSTGRES_PASSWORD`
- `dev`: `/dev-pgadmin/PGADMIN_DEFAULT_PASSWORD`, `/dev-postgres-exporter/DATA_SOURCE_URI`

## Useful commands

```sh
kubectl get clustersecretstore
kubectl get externalsecret -A

kubectl -n postgres get externalsecret postgres-credentials
kubectl -n postgres get secret postgres-secret-infisical \
  -o go-template='{{range $key,$value := .data}}{{printf "%s\n" $key}}{{end}}'

# Force immediate re-sync
kubectl annotate es <external-secret-name> force-sync=$(date +%s) --overwrite -n <namespace>
```
