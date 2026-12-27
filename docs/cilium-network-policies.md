# Cilium Network Policies — Evaluation Model & Rehearsal Guide

> Reference notes for `k3s-homelab` (Cilium `1.20.6`). Complements [`CNI-flannel-vs-cilium.md`](./CNI-flannel-vs-cilium.md).

---

## 1. Core Evaluation Model (Zero Magic)

In Kubernetes and Cilium, **a pod is ALLOW ALL (wide open) until a policy actually selects it.**

"Deny by default" only kicks in on a pod **when at least one policy's `endpointSelector` / `podSelector` matches that pod** (and covers that direction: `ingress` or `egress`).

When **multiple** policies match the same pod (`CiliumClusterwideNetworkPolicy` + `CiliumNetworkPolicy` + standard K8s `NetworkPolicy`), Cilium does **not** use top-to-bottom precedence (unlike OPNsense). Instead, it evaluates **Ingress** and **Egress** independently using 3 rules:

1. **Implicit `enableDefaultDeny: true`:**
   - Any `CiliumNetworkPolicy` with an `ingress:` block implicitly sets `enableDefaultDeny.ingress: true` (unless you explicitly write `false`).
   - Any `CiliumNetworkPolicy` with an `egress:` block implicitly sets `enableDefaultDeny.egress: true`.
   - Standard Kubernetes `networking.k8s.io/v1 NetworkPolicy` works the same way (`policyTypes: [Egress]` flips default-deny egress ON).
2. **Lock switch = `OR` (any `true` locks the pod):**
   - If **zero** matching policies set `enableDefaultDeny: true` → pod stays **ALLOW ALL**.
   - If **at least one** matching policy sets `enableDefaultDeny: true` → pod becomes **DEFAULT DENY**.
   - `enableDefaultDeny: false` does **not** unlock a pod locked by another policy — it simply means *"this policy file itself blocks nothing."*
3. **Allowed traffic = `UNION` (keys on a keyring):**
   - When a pod is in default-deny mode, Cilium merges (`∪`) every matching policy's allow rules (`Policy A ∪ Policy B ∪ Policy C`).
   - Order doesn't matter; every policy targeting e.g. `postgres` simply adds its allowed clients.
   - *(Only explicit `ingressDeny` / `egressDeny` blocks subtract from the union.)*

### Inspect the exact compiled policy live (no mental math)

```sh
# See INGRESS ENFORCEMENT / EGRESS ENFORCEMENT (Enabled/Disabled) per pod:
kubectl -n kube-system exec ds/cilium -- cilium-dbg endpoint list

# Inspect the exact compiled BPF policy table for one endpoint ID:
kubectl -n kube-system exec ds/cilium -- cilium-dbg bpf policy get <endpoint-id>
```

---

## 2. How Cilium's L7 DNS Proxy Actually Works Under the Hood

Syntactically, `rules.dns: [{ matchPattern: "*" }]` has **nothing to do with Hubble** — it is an **L7 DNS allowlist filter** whose glob `*` matches (allows) every domain.

Cilium has no separate `parseDNS: true` knob. Instead, Cilium uses the presence of `rules.dns` on port 53 to switch DNS packets from the opaque L4 fast path into `cilium-agent`'s built-in **L7 DNS Proxy**:

```text
WITHOUT rules.dns (L4 fast path — opaque payload):
  Pod ──► Cilium eBPF (:53 allowed) ──► CoreDNS
          (cilium-agent never reads the DNS query/answer; toFQDNs cannot work)

WITH rules.dns: [{ matchPattern: "*" }] (L7 DNS proxy):
  Pod ──► Cilium eBPF ──► Cilium Agent L7 DNS Proxy ──► CoreDNS
                                │
                                ├── 1. Evaluates `matchPattern: "*"` (allows all lookups)
                                ├── 2. Caches `FQDN → IP` in cilium-agent (used by `toFQDNs` rules)
                                └── 3. Emits structured L7 DNS event to monitor ring buffer
                                       └─► Hubble UI passively reads ring buffer & shows domain names
```

**Takeaway:** Hubble is just a passive reader of `cilium-agent`'s ring buffer. Putting `rules.dns: [{ matchPattern: "*" }]` on port 53 is purely the trigger that turns on `cilium-agent`'s L7 DNS proxy so `toFQDNs` works and domain names appear in Hubble.

---

## 3. How Cilium Envoy L7 HTTP Policies (`rules.http`) Work Under the Hood

Just like `rules.dns` triggers `cilium-agent`'s L7 DNS proxy, adding `rules.http` to any `toPorts` block tells Cilium's eBPF datapath to transparently redirect that port's TCP stream through the node-local **`cilium-envoy`** DaemonSet (`tproxy`).

```text
WITHOUT rules.http (L4 fast path — opaque TCP):
  Gateway / Traefik ──► Cilium eBPF (:8080 allowed) ──► App Pod
                        (Hubble sees TCP SYN/ACK only; no URL path, status code, or latency)

WITH rules.http (Cilium Envoy L7 proxy):
  Gateway / Traefik ──► Cilium eBPF ──► local cilium-envoy DaemonSet ──► App Pod
                                              │
                                              ├── 1. Enforces HTTP method / path rules (returns 403 on deny)
                                              ├── 2. Emits structured L7 HTTP flow to Hubble UI
                                              │      (method, URL path, HTTP status code, per-request latency)
                                              └── 3. Feeds namespace-scoped `httpV2` metrics to Prometheus/Grafana
```

### Pattern A: Method Allowlist + Full L7 Visibility (`normal-ass-note`, `pgadmin`, `agentgateway`, `kanboard`)

```yaml
# With rules.http, Cilium's eBPF redirects that pod's traffic through the local cilium-envoy DaemonSet.
# Hubble UI shows HTTP method, URL path, status codes, and per-request latency (not just TCP packets!)
rules:
  http:
    - method: "GET"
    - method: "POST"
    - method: "PUT"
    - method: "PATCH"
    - method: "DELETE"
    - method: "HEAD"
    - method: "OPTIONS"
```

### Pattern B: Strict Path + Method Filtering (`agentgateway` for `coder-workspace`)

Allows Coder workspaces to call LLM inference endpoints (`/v1/*`) directly in-cluster while Envoy blocks UI/OIDC paths with HTTP **`403 Access denied`**:

```yaml
rules:
  http:
    - method: "POST"
      path: "/v1/.*"
    - method: "GET"
      path: "/v1/.*"
```

### Pattern C: Observe-All / WebSocket-Safe Visibility (`coder`)

Use `- {}` when an app relies on WebSocket upgrades (VS Code Browser, web terminals) and you want full Hubble L7 HTTP telemetry without risking blocking custom upgrade flows:

```yaml
rules:
  http:
    - {}
```

### Note on Cilium Gateway API Identity (`fromEntities: [ingress]`)

Apps exposed via Traefik match `fromEndpoints` (`kube-system`, `app.kubernetes.io/name: traefik`). Apps exposed via Cilium Gateway API (`kube-system/dev-gw`) receive traffic directly from `cilium-envoy`, which carries Cilium's reserved **`ingress`** entity identity — so their policy matches `fromEntities: [ingress]` instead of a Traefik pod selector.

---

## 4. The 3 Policy Archetypes in This Cluster (Rehearsal Examples)

We use the **App-Co-Located** pattern: every app/infra folder owns **one** `network-policy*.yaml` file declaring **both `ingress:` and `egress:`**, referencing shared LAN IP aliases from [`infrastructure/cilium/32-cidr-groups.yaml`](../infrastructure/cilium/32-cidr-groups.yaml) (`CiliumCIDRGroup`, the OPNsense Alias equivalent).

### Group 1: Strict Egress + Local L7 DNS Proxy (`rules.dns: [{ matchPattern: "*" }]`)
Every locked-down app that resolves DNS turns on the L7 DNS proxy locally in its own policy file:

- **Internal + single-domain internet:** `apps/agentgateway/base/network-policy.yaml` (CoreDNS L7 + `postgres:5432` + `fusion-services:443` + `openrouter.ai` / `*.openrouter.ai` `:443`).
- **Internal only (zero internet):** `apps/normal-ass-note/base/network-policy.yaml` (CoreDNS L7 + `postgres:5432` only), `pgadmin`, `kanboard`, `monitoring/*`, `external-secrets/*`, `hubble-ui`, `longhorn-ui`, `argocd` controllers.
- **Inverted public-internet-only jail:** `apps/stremio/base/network-policy.yaml` and `argocd-repo-server` (CoreDNS L7 + `0.0.0.0/0` **excluding** `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, `100.64.0.0/10` — zero cluster/VLAN/tailnet access).

```yaml
# Minimal Group 1 pattern (e.g. apps/normal-ass-note/base/network-policy.yaml)
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: normal-ass-note
spec:
  endpointSelector:
    matchLabels:
      app.kubernetes.io/name: normal-ass-note
  ingress:
    - fromEndpoints:
        - matchLabels:
            k8s:io.kubernetes.pod.namespace: kube-system
            app.kubernetes.io/instance: traefik-kube-system
            app.kubernetes.io/name: traefik
      toPorts:
        - ports: [{ port: "8080", protocol: TCP }]
  egress:
    - toEndpoints:
        - matchLabels:
            k8s:io.kubernetes.pod.namespace: kube-system
            k8s:k8s-app: kube-dns
      toPorts:
        - ports: [{ port: "53", protocol: UDP }, { port: "53", protocol: TCP }]
          rules:
            dns: [{ matchPattern: "*" }]   # Enables Cilium Agent L7 DNS Proxy locally
    - toEndpoints:
        - matchLabels:
            k8s:io.kubernetes.pod.namespace: postgres
            app: postgres
      toPorts:
        - ports: [{ port: "5432", protocol: TCP }]
```

### Group 2: Strict Zero-Egress (`egress: []` — Not Even DNS)
Three workloads in this cluster never need to initiate outbound connections at all:
- **`homelab-pi-dashboard/pi-dashboard`** (`apps/pi-dashboard/base/network-policies.yaml`)
- **`postgres/postgres`** (`apps/postgres/base/network-policy.yaml`)
- **`argocd/argocd-redis`** (`infrastructure/argocd/20-network-policies.yaml`)

```yaml
# Minimal Group 2 pattern (e.g. apps/postgres/base/network-policy.yaml)
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: postgres-default-deny
spec:
  endpointSelector:
    matchLabels:
      app: postgres
  enableDefaultDeny:
    ingress: true
    egress: true
  # Cilium v1.20 requires at least one non-empty rule item; reserved entity `none` matches nothing.
  ingress:
    - fromEntities: [none]   # Allowed clients are unioned in by components/{lan,backup} & overlays/shared
  egress:
    - toEntities: [none]     # Blocks 100% of outbound traffic, including CoreDNS :53
```

### Group 3: Open by Default Until Explicitly Restricted (No Policy Selects Them)
Because Kubernetes/Cilium is allow-all until a policy selects a pod, these pods remain open intentionally:
- **`kube-system` core** (`cilium*`, `coredns`, `traefik`, `hubble-relay`, `metrics-server`, `kube-vip`, `local-path-provisioner`): No policy selects them → **Ingress OPEN, Egress OPEN**. *(Only `hubble-ui`, `hubble-ui-oauth2-proxy`, and `traefik-dashboard-oauth2-proxy` in `kube-system` are selected by policies, so only those 3 are locked down.)*
- **`longhorn-system` storage dataplane:**
  - `longhorn-ui` & `longhorn-oauth2-proxy`: selected by `infrastructure/longhorn/40-network-policies.yaml` → **locked down IN + OUT**.
  - `longhorn-manager` & `instance-manager`: Longhorn's Helm chart creates **Ingress-only** `NetworkPolicy` objects (`policyTypes: [Ingress]`) → **Ingress restricted, Egress OPEN** (dynamic per-volume ephemeral replica ports across nodes).
  - `csi-*`, `engine-image`, `driver-deployer`, `longhorn-global-manager`: No policy selects them → **Ingress OPEN, Egress OPEN**.
- **`tailscale`** (`operator`, `traefik-ingress-proxies-0`): No policy selects them → **Ingress OPEN, Egress OPEN** (needed for dynamic UDP/STUN/DERP relays).
- **Any brand-new app / debug pod:** Starts open until you observe its real dependencies and add its local `network-policy.yaml`.

---

## 5. Archived Reference: Non-Blocking Cluster-Wide DNS Policy (`hubble-dns-visibility`)

Before we moved `rules.dns: [{ matchPattern: "*" }]` locally into every app's policy (so zero `CiliumClusterwideNetworkPolicy` objects exist live), we used a single cluster-wide non-blocking policy to observe DNS on unmanaged pods.

It is preserved here as a learning reference showing how `CiliumClusterwideNetworkPolicy`, `NotIn` exclusions, `enableDefaultDeny: false`, and `rules.dns` interact:

```yaml
# Archived reference — NOT deployed live (replaced by local rules.dns per app).
apiVersion: cilium.io/v2
kind: CiliumClusterwideNetworkPolicy
metadata:
  name: hubble-dns-visibility
spec:
  description: "Observe DNS/FQDN queries in Hubble UI without blocking egress"
  endpointSelector:
    # NOT applied to these apps and namespaces:
    #   - kube-system (avoids CoreDNS proxy recursion)
    #   - homelab-pi-dashboard, postgres, argocd-redis (zero-egress pods: without this
    #     exclusion, UNION of this policy + local `egress: []` would accidentally allow
    #     them to egress to kube-dns :53)
    matchExpressions:
      - key: k8s:io.kubernetes.pod.namespace
        operator: NotIn
        values:
          - kube-system
          - homelab-pi-dashboard
      - key: app
        operator: NotIn
        values:
          - postgres
      - key: app.kubernetes.io/name
        operator: NotIn
        values:
          - argocd-redis
  enableDefaultDeny:
    # Disable cluster-wide default-deny so unmanaged infra (Longhorn, Tailscale)
    # and new/debug pods stay open until restricted by their own local policies.
    # Remember: `false` never unlocks a pod whose local policy has default-deny ON.
    egress: false
    ingress: false
  egress:
    # WITHOUT rules.dns:  Pod DNS lookup -> Cilium eBPF -> CoreDNS
    # WITH rules.dns:     Pod DNS lookup -> Cilium eBPF -> Cilium Agent L7 DNS Proxy -> CoreDNS
    # Cilium Agent L7 DNS Proxy:
    #   1. Checks `matchPattern: "*"` (allows all DNS lookups) before forwarding to CoreDNS
    #   2. Stores `FQDN -> IP` in Cilium Agent cache (used by `toFQDNs` rules)
    #   3. Emits L7 DNS event on monitor ring buffer (read passively by Hubble UI)
    - toEndpoints:
        - matchLabels:
            k8s:io.kubernetes.pod.namespace: kube-system
            k8s:k8s-app: kube-dns
      toPorts:
        - ports:
            - port: "53"
              protocol: UDP
            - port: "53"
              protocol: TCP
          rules:
            dns:
              - matchPattern: "*"
```

**Why we retired it in favor of local `rules.dns`:**
- Zero cluster-wide policy magic — every pod's behavior lives 100% in its own `network-policy*.yaml`.
- Zero `NotIn` exclusion list to keep in sync whenever you add a new zero-egress pod.
- Zero unnecessary L7 DNS proxy CPU/latency on unmanaged dataplane pods like `longhorn-system`.
