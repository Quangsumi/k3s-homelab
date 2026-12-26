# CNI Networking Model: Flannel vs. Cilium

> Reference notes for the K3s homelab (`whyachi` `192.168.30.21`, `huge` `192.168.30.23`, `minotaur` `192.168.30.25` on VLAN 30, routed by Blip OPNsense `192.168.30.1`).

---

## 1. The Old Model: Flannel + `kube-proxy` + `kube-router`

Default K3s splits cluster networking across **3 separate tools**, all built on classic Linux bridges (`cni0`) and `iptables` chains:

```text
Pod A (10.42.1.5 on huge) ──► cni0 bridge ──► flannel.1 (wrap in UDP 8472)
                                                    │
    VLAN 30 (only knows 192.168.30.x)               ▼
    [Outer: 192.168.30.23 → 192.168.30.25 :8472] [Inner: 10.42.1.5 → 10.42.2.8]
                                                    │
Pod B (10.42.2.8 on minotaur) ◄── cni0 bridge ◄── flannel.1 (unwrap)
```

| Tool | Job | Mechanism |
|---|---|---|
| **Flannel** | Moves Pod-to-Pod packets across nodes | Linux bridge (`cni0`) + VXLAN UDP wrapper (`flannel.1`) |
| **`kube-proxy`** | Translates `ClusterIP` (`10.43.x.x`) & `NodePort` to Pod IPs | Long sequential `iptables` chains |
| **`kube-router`** | Enforces Kubernetes `NetworkPolicy` | Another layer of `iptables` + `ipset` rules |

**Key takeaway:** Flannel *only* transports packets from node to node. Services, firewalls, LoadBalancers (`MetalLB`), and observability all had to be bolted on as separate components.

---

## 2. Why Cilium Feels Like “Infinity” (and Why It Isn’t)

Cilium replaces those separate `iptables` layers with **one engine**: **eBPF programs** attached directly to the Linux kernel’s network hooks where every packet enters and leaves a Pod or NIC.

Because Cilium already sees every packet at that choke point, it exposes optional modules for different networking jobs—like a **toolbox with 5 drawers, where most drawers stay closed until you want them**.

### Bonus Superpower: Identity-Based Security (vs. IP Lists)
- **Old (`kube-router` / `iptables`):** Every time a Pod starts or restarts, its IP changes, so every node has to rewrite `iptables`/`ipset` lists (causing races like the `postgres-backup` startup retry in commit `5f437f6`).
- **Cilium (eBPF):** Assigns each set of Pod labels (e.g. `app=postgres-backup`) a numeric **Security Identity** and evaluates policies in O(1) eBPF hash maps—fast, deterministic, and no IP-list churn.

---

## 3. Cilium’s Pod-to-Pod Routing Model (Only 2 Modes)

When moving packets between Pods, Cilium only has **2 routing modes**:

### Mode 1: Tunnel / Encapsulation (`routingMode: tunnel` — Default)
- **Same mental model as Flannel:** wraps Pod-to-Pod packets inside a Node-to-Node UDP packet (**VXLAN** or **Geneve**).
- **Pros:** Zero router/VLAN configuration; works everywhere out of the box.
- **Cons:** ~50 bytes outer header overhead (MTU ~1450) and tiny CPU wrap/unwrap cost (negligible in a 3-node homelab).
- **Best for:** Day 1 cutover.

### Mode 2: Native Routing (`routingMode: native` — No Wrapper)
- Raw Pod packets (`10.42.1.5 → 10.42.2.8`) go straight onto VLAN 30 with **no Node-IP wrapper**:

```text
Pod A (10.42.1.5 on huge) ──► raw packet: 10.42.1.5 → 10.42.2.8 ──► VLAN 30 ──► Pod B (10.42.2.8 on minotaur)
```

Because there is no outer Node IP, the network needs routes showing which node owns each Pod CIDR (`10.42.1.0/24 → huge`, `10.42.2.0/24 → minotaur`). Two homelab ways to do this:
1. **Direct L2 Node Routes (`autoDirectNodeRoutes: true`):** Since `whyachi`, `huge`, and `minotaur` share VLAN 30, Cilium installs the Pod CIDR routes directly into each VM’s Linux routing table. **Blip isn’t involved.**
2. **BGP (`bgpControlPlane`):** Cilium peers via BGP with **Blip (OPNsense `os-frr`)** so Blip learns Pod CIDRs and/or LoadBalancer VIPs. *(With Blip’s default-deny inter-VLAN rules, other VLANs still cannot bypass Ingress unless explicitly permitted.)*

> **Note on Encryption:** WireGuard / IPsec node-to-node encryption is **not** a third routing mode—it is an optional toggle that works on top of either Tunnel or Native mode.

---

## 4. The 5-Drawer Toolbox (Everything Else in Cilium)

| Drawer | What it does | Replaces | Homelab Plan |
|---|---|---|---|
| **1. Pod Networking (CNI)** | Tunnel (VXLAN/Geneve) or Native (L2 routes / BGP); IPAM (`kubernetes` or `cluster-pool`) | Flannel | **Implemented:** Direct L2 Native (`autoDirectNodeRoutes: true`) + `ipam.mode: kubernetes` |
| **2. Services & Edge** | `kube-proxy` replacement; L2 Announcements or BGP LB; Ingress / Gateway API; Egress Gateway | `kube-proxy`, MetalLB, Traefik | **Implemented:** `kube-proxy` replacement + **Cilium BGPv2 + Blip `os-frr`** (`192.168.31.10`/`.11`, retires MetalLB)<br>**Keep:** Traefik & `kube-vip` |
| **3. Security & Firewalls** | Standard `NetworkPolicy`; `CiliumNetworkPolicy` (FQDN/DNS egress & L7 HTTP); Host Firewall; WireGuard encryption; Mutual Auth (SPIFFE) | `kube-router` + upgrades | **Implemented:** App-co-located IN+OUT `CiliumNetworkPolicy` per app/infra + shared `CiliumCIDRGroup` aliases (see [`cilium-network-policies.md`](./cilium-network-policies.md))<br>**Optional later:** WireGuard, Host Firewall |
| **4. Observability** | **Hubble** (live service map UI, CLI, flow logs, Prometheus metrics) | *(New capability)* | **Implemented:** Hubble Relay + UI (`hubble.internal.quangsumi.dev`) + bounded namespace/BGP metrics → Tantrum |
| **5. Tuning & Multi-Cluster** | Bandwidth Manager + TCP BBR; Cluster Mesh | Linux HTB / multi-cluster | **Optional later:** Bandwidth Manager for noisy pods; skip Cluster Mesh |

---

## 5. External Traffic Cheat Sheet: L2 ARP vs. BGP, `Local` vs. `Cluster`, and SNAT

Example flow: Admin laptop (`192.168.40.196`) → `pg.k3s.lab` (`192.168.30.211`) where Postgres runs on `huge`.

```text
External client (192.168.40.196)
       │
       ▼
  Blip (OPNsense) ──► VLAN 30: "Who owns 192.168.30.211?"
                           │
         ┌─────────────────┴──────────────────┐
         ▼                                    ▼
   L2 / ARP mode                          BGP mode (Blip os-frr)
   One node holds ARP Lease               Only nodes WITH the pod
   (MetalLB checks pod location;          advertise /32 to Blip
    Cilium L2 v1.16–1.18 does NOT)        (pod-aware!)
```

- **`externalTrafficPolicy: Local`** — Preserves real client IP (`192.168.40.196`) with **no SNAT**, so `NetworkPolicy` `ipBlock` and `pg_hba.conf` see the laptop IP.
  - **Works with:** MetalLB L2, Cilium BGP (Blip FRR).
  - **Breaks with:** Cilium L2 Announcements (v1.16–1.18) — if a node *without* the Postgres pod wins the ARP lease, `Local` forbids forwarding to `huge`, so packets are **blackholed** (silently dropped).
- **`externalTrafficPolicy: Cluster`** — Any node can receive the packet and forward it to `huge`, **SNATing** the source IP to the receiving K3s node IP (`192.168.30.21/.23/.25`) so replies return symmetrically.
  - **Note:** `loadBalancerSourceRanges` is still enforced in eBPF **before** SNAT!
  - Works out of the box with Cilium L2 Announcements if `pg_hba.conf` + `NetworkPolicy` allow the K3s node IPs (while keeping `hostssl + scram-sha-256 + clientcert=verify-full`).

---

## 6. Homelab-Specific Guardrails to Remember

1. **Tailscale Operator (`traefik-tailscale-ha`, currently paused):** Manifests remain in `infrastructure/tailscale/` and `argocd/envs/shared/tailscale.yaml` for easy re-enable. While paused, `socketLB.hostNamespaceOnly` is `false` (full in-pod socket LB). **If you re-enable Tailscale**, flip `socketLB.hostNamespaceOnly: true` in `infrastructure/cilium/values.yaml` so Cilium doesn’t rewrite `ClusterIP` sockets before Tailscale proxy pods intercept them, and keep `devices: ens18` so Cilium ignores `tailscale0`.
2. **`kube-vip` (`192.168.30.69:6443`):** **Permanent** requirement (not temporary for migration). Keep `kube-vip` for control-plane API HA, and keep Cilium’s `k8sServiceHost: "192.168.30.69"` (numeric IP, not `kube-vip.lab`) so `cilium-agent` never deadlocks waiting on CoreDNS after a VM reboot when `kube-proxy` is disabled.
3. **Tantrum Prometheus TSDB (30d / 12GB budget):** Keep per-pod / per-DNS high-cardinality detail inside **Hubble UI’s in-memory ring buffer** (zero disk cost). For Tantrum Grafana metrics, scope Hubble metrics to `namespace`/`workload` and enforce bounded labels + `max_streams` at `otel-gateway` (same pattern as Blip NetFlow).
4. **Bandwidth Control Layers (Complementary, Not Overlapping):**
   - **Proxmox VM NIC limit:** Hard ceiling for the whole VM (protects physical host/Corosync).
   - **Longhorn UI limits:** Throttles Longhorn’s own rebuild/snapshot/backup jobs.
   - **Cilium Bandwidth Manager + BBR:** Optional per-pod egress caps (`kubernetes.io/egress-bandwidth`) + lockless eBPF pacing for noisy pods like Coder workspaces.
