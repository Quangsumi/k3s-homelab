# Authentication inside Pod
ServiceAccount gives a pod an identity when that pod calls the Kubernetes API

Pod -> ServiceAccount token -> API Server -> RBAC  

```yaml
# For pod that does not call the Kubernetes API
automountServiceAccountToken: false
```

```yaml
# For a pod that needs the API
#   -> create ServiceAccount
#   -> create Role
#   -> create RoleBinding to bind SA with Role
#   -> mount the SA to the pod
spec:
  template:
    spec:
      # Token mounting remains enabled
      serviceAccountName: prometheus 
      automountServiceAccountToken: true
```

# Every Authentication Model Flow
  
### Client Certificate
```
kubectl -> Certificate -> API verifies certificate -> Alice -> RBAC
```
```
Alice's kubeconfig
  ├── cluster address and public CA
  ├── Alice's private key
  └── certificate saying CN=alice (username=alice)
                 │
                 ▼
API identifies user as "alice"
                 │
                 ▼
RoleBinding grants alice access
```
- Generate alice.key, alice.crt signed by Root CA
- Create RBAC/RoleBinding for Alice
- Give Alice kubeconfig that include .key/.crt,

> The Root CA is installed when k3s is installed

```yaml
# Bind Alice identity with roles
# 
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: alice-view
  namespace: monitoring
subjects:
  - kind: User
  # Alice's kubeconfig will include this identity, 
  # k3s server will check what permission this identity 
  # have when she perform kubectl
    name: alice  
    apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: ClusterRole
  name: view
  apiGroup: rbac.authorization.k8s.io
```

> Cons: 100 employess, need to generate 100 certs, need to distribute/rotate/revoke/... each of them -> hard to manange

### OIDC Provider

```
kubectl -> JWT -> API verifies JWT signature -> Alice -> RBAC
```

```yaml
# When Kubernetes Server recieves the JWT token, 
# it verifies if JWT is signed by that OIDC Issuer.
# 
# cat /etc/rancher/k3s/authentication.yaml
# 
apiVersion: apiserver.config.k8s.io/v1
kind: AuthenticationConfiguration
jwt:
  - issuer:
      url: https://auth.lab/realms/homelab
      certificateAuthority: |
        -----BEGIN CERTIFICATE-----
        ...
        -----END CERTIFICATE-----
      audiences:
        - kubelogin-standard-flow
        - kubelogin-device-flow
        - headlamp-tantrum

      # Accept ID tokens with an audience from the list above.
      audienceMatchPolicy: MatchAny

    # Authentication: 
    # extract these claims from id token 
    # (preferred_username and groups)
    claimMappings:
      username:
        claim: preferred_username
        prefix: "oidc:"
      groups:
        claim: groups
        prefix: "oidc:"

    # Authorization: 
    # RBAC rules bind with extracted username/group,
    # it's succeeded if there are role bindings configured for them
    # 
    # see ../rbac/cluster/
```

### ServiceAccount

A ServiceAccount is not a human. It is an identity for a pod.

```
Pod -> ServiceAccount JWT -> API verifies JWT -> system:serviceaccount:... -> RBAC
```

```sh
# Get a short-live token for system:serviceaccount:monitoring:grafana-serviceaccount
k create token grafana-serviceaccount --duration=8h 
```

Pods like Cert-manager, Longhorn, Argo CD, ... that manages Kubernetes gets a ServiceAccount with scoped RBAC.

They can call `https://kubernetes.default.svc` (Kubernetes API) to create Deployments, update Services, watch Pods, ...

The API request is identical to OIDC (Authorization: Bearer <JWT>), but the difference is who issued the JWT.

> JWT token: K8s API issue/sign it, give it to ServiceAccount, then ServiceAccount can communicate with it.

Pods like Pi-dashboard, pgAdmin, Postgres, ... that doesn't need to know Kubernetes exists and should not receive an API token.

### Authentication Proxy (in front of Kubernetes)

The proxy is responsible for: authenticating users, forwarding requests, telling Kubernetes (User = alice, Groups = developers)

```
kubectl 
  -> GET /api/v1/pods 
  -> Proxy forward: 
        X-Remote-User: alice
        X-Remote-Group: developers 
  -> API Server trust the proxy
  -> RBAC
```

Tailscale API server proxy:
```
Tailscale Client -> Tailscale API Proxy -> API Server -> RBAC
```

### Authentication Webhook (Kubernetes asks another service)

When the authentication system cannot issue OIDC tokens, No OAuth, No JWT, Just a proprietary API.

They write a webhook:
```
kubectl -> Bearer Token -> API Server -> [Webhook check if token valid -> Legacy API -> Webhook response] -> RBAC
```
