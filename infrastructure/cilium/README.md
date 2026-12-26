# Cilium CNI, BGP Control Plane & Hubble UI

Replaces K3s default **Flannel**, **`kube-router`**, **`kube-proxy`**, and **MetalLB** with a single Cilium eBPF dataplane across `whyachi` (`.30.21`), `huge` (`.30.23`), and `minotaur` (`.30.25`).

## Architecture

- **Layer 0 (Core):** `kubeProxyReplacement: true`, `k8sServiceHost: 192.168.30.69` (permanent numeric `kube-vip` IP to avoid CoreDNS boot deadlocks), `socketLB.hostNamespaceOnly: true` (required for `tailscale-operator`), `devices: ens18`, `ipam.mode: kubernetes`.
- **Layer 1 (Pod-to-Pod):** Direct L2 native routing (`routingMode: native`, `autoDirectNodeRoutes: true`, `ipv4NativeRoutingCIDR: 10.42.0.0/16`). Pod CIDRs remain private to VLAN 30 and are **not** advertised to Blip.
- **Layer 2 (BGP VIPs):** Cilium BGPv2 (ASN `65030`) peers with Blip OPNsense `os-frr` (`192.168.30.1`, ASN `65001`) using TCP MD5 (`cilium-bgp-auth`) and `3s/9s` timers. Advertises only `/32` `LoadBalancerIP` routes from `192.168.31.0/24` for Services labeled `bgp.homelab/expose: "true"`:
  - `192.168.31.10` — `kube-system/traefik-lan` (`externalTrafficPolicy: Local`)
  - `192.168.31.11` — `postgres/postgres-lan` (`externalTrafficPolicy: Local` + `loadBalancerSourceRanges`)
- **Layer 3 (Hubble UI & Metrics):** Hubble Relay + UI published at `https://hubble.internal.quangsumi.dev` behind Traefik + `oauth2-proxy` (Keycloak `hubble-ui` client). Per-app `CiliumNetworkPolicy` files enable Cilium's L7 DNS proxy (`rules.dns: [{ matchPattern: "*" }]`) locally. Bounded namespace-scoped Hubble metrics (`:9965`) and Cilium/BGP metrics (`:9962`) are scraped by `prometheus-agent` (`apps/monitoring/base/prometheus-agent/config/scrapes/network.yml`).

## Prerequisites (Before Cutover)

1. **Infisical (`shared` environment):**
   - `/cilium/BGP_MD5_PASSWORD` — strong shared TCP MD5 secret (must match Blip `os-frr` neighbor password).
   - `/hubble/OAUTH2_PROXY_CLIENT_SECRET` — Keycloak client secret for `hubble-ui`.
   - `/hubble/OAUTH2_PROXY_COOKIE_SECRET` — 32-byte random cookie secret (`openssl rand -base64 32 | tr -- '+/' '-_'`).
2. **Keycloak (`homelab` realm):**
   - Create confidential OIDC client `hubble-ui`, redirect URI `https://hubble.internal.quangsumi.dev/oauth2/callback`, client role `cr-hubble-ui-oauth2-proxy-access` assigned to authorized users.
3. **Blip (OPNsense):**
   - Install `os-frr`, configure BGP local ASN `65001`, ECMP multipath enabled, neighbors `192.168.30.21`, `.23`, `.25` (ASN `65030`, matching MD5 password, `3s/9s` timers), and inbound prefix-list `permit 192.168.31.0/24 le 32`.
   - Firewall: allow TCP `179` between K3s nodes and `192.168.30.1`; update `opt8` (`cloudflared1`) TCP `443` rule destination from `192.168.30.210` to `192.168.31.10`.
   - Unbound DNS: point `k3s.lab` / `*.internal.quangsumi.dev` (including `hubble.internal.quangsumi.dev`) → `192.168.31.10` and `pg.k3s.lab` → `192.168.31.11` (and point OPNsense alias `K3S_TRAEFIK_IP` to `k3s.lab`).

## Single-Window Cutover Steps

1. Run K3s off-host backup (`ansible/playbooks/k3s-backup/main.yml` → Hydra).
2. Stop `k3s-agent` on `huge` and `minotaur`, then stop `k3s` on `whyachi`.
3. Take Proxmox VM snapshots of `whyachi` (101), `huge` (104), and `minotaur` (106).
4. On the control plane (`whyachi`), update `/etc/rancher/k3s/config.yaml` (workers inherit these from the server; do not put server-only flags in worker `config.yaml`):
   ```yaml
   flannel-backend: "none"
   disable-network-policy: true
   disable-kube-proxy: true
   disable:
     - servicelb
   ```
   and on all 3 K3s VMs delete stale Flannel CNI configs (`sudo rm -f /etc/cni/net.d/*flannel* /var/lib/rancher/k3s/agent/etc/cni/net.d/*flannel*`).
5. Reboot `whyachi`, then `huge` and `minotaur` (clears `flannel.1`, `cni0`, and legacy `iptables` rules cleanly).
6. Bootstrap Cilium via Helm once `192.168.30.69:6443` answers:
   ```sh
   helm repo add cilium https://helm.cilium.io/ && helm repo update
   helm install cilium cilium/cilium \
     --version 1.20.6 \
     --namespace kube-system \
     -f infrastructure/cilium/values.yaml
   ```
7. Verify `cilium status --wait`, sync Argo CD (`root` → `cilium`, `traefik`, `postgres`, `monitoring`, prune `metallb`), and confirm BGP peers (`cilium bgp peers`) and routes (`cilium bgp routes available ipv4 unicast`).

## Network Policies (App-Co-Located Pattern)

Every application and infrastructure folder owns its complete ingress + egress `CiliumNetworkPolicy` in a single local `network-policy*.yaml` file (including local L7 DNS proxy parsing via `rules.dns: [{ matchPattern: "*" }]` on every non-zero-egress workload).

Only one shared policy building block lives here:

- **`32-cidr-groups.yaml`** — Reusable OPNsense-style IP aliases (`CiliumCIDRGroup`: `fusion-services`, `tantrum-observability`, `hydra-storage`, `blip-dns`, `postgres-lan-clients`) referenced via `cidrGroupRef` inside each workload's policy.

Core cluster dataplane pods (`kube-system` CNI/DNS/Traefik/kube-vip, `longhorn-system` dynamic replica storage engine, and `tailscale` NAT/DERP) are intentionally unmanaged so they stay open by default. See [`docs/cilium-network-policies.md`](../../docs/cilium-network-policies.md) for the full policy evaluation model and examples.
