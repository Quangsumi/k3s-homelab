# kubectl access

Grants people access to Kubernetes API, through `kubectl` after Keycloak login.

## Three separate permission levels

| Action | Who authorizes it? | Configuration location |
| --- | --- | --- |
| A person uses `kubectl` | K8s checks that person's groups | This `rbac/` directory |
| A person signs into app to uses features | The app or OAuth2 Proxy checks app permissions after Keycloak login | Each app's OIDC settings and app role assignments |
| An app creates or reads K8s objects | K8s checks the app's ServiceAccount | The app's own RBAC manifests or Helm chart |

Example: creating a Coder workspace through the website:

```text
Person -> Keycloak login -> Coder checks application permissions
                              -> Coder provisioner uses its ServiceAccount
                                  -> Kubernetes checks ServiceAccount RBAC
                                      -> workspace Deployment and PVC
```

## When to add narrower access

```yaml
# Example: a support person needs to inspect workspace Pods and 
# logs without changing them or reading workloads in other namespaces. 
# 
# 1/ Add them to Keycloak group `grp-kubernetes-coder-viewer`, 
# 2/ Add this manifest to `rbac/coder-workspace-viewers.yaml`:
# 
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: keycloak-coder-workspace-viewers

  # scope this user at this namespace
  namespace: dev-coder-workspaces 
subjects:
  - kind: Group

    # Prefixes K3s Server the username and groups with `oidc:`
    name: oidc:grp-kubernetes-coder-viewer 
    apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: ClusterRole
  name: view
  apiGroup: rbac.authorization.k8s.io

# Use a custom Role when only a few operations are needed
```

## OIDC login and certificate trust

```text
1. Laptop OIDC plugin -> HTTPS -> Caddy -> Keycloak
   Trust: laptop's homelab-root-v2.crt; browser uses its own trust store

2. Keycloak -> ID token containing identity and groups -> laptop

3. kubectl -> HTTPS + ID token -> K3s API
   Trust: Kubernetes API CA in kubeconfig

4. K3s -> HTTPS -> Keycloak discovery and public signing keys through Caddy
   Trust: Homelab Root CA v2 in K3s authentication configuration

5. K3s validates token -> extracts oidc:<group> -> evaluates RBAC bindings
```

| Certificate/key | Purpose |
| --- | --- |
| Homelab Root CA v2 | Trust HTTPS served by Caddy at `auth.lab` |
| Kubernetes API CA | Trust the K3s API endpoint |
| Keycloak public signing keys (JWKS) | Verify Keycloak's ID-token signatures |

```yaml
# /etc/rancher/k3s/authentication.yaml
kube-apiserver-arg:
  - "authentication-config=/etc/rancher/k3s/authentication.yaml"
```

The laptop's `kubectl oidc-login` exec configuration uses:

```text
--oidc-issuer-url=https://auth.lab/realms/homelab
--oidc-client-id=kubelogin-standard-flow
--certificate-authority=C:\Users\<user>\.kube\homelab-root-v2.crt
```
