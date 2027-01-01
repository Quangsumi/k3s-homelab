# On-Demand Network DPI with `ntopng` (`ntopng1`, CT 116)

> On-demand **ntopng Community Edition** (nDPI) passive traffic explorer running in an unprivileged Proxmox LXC on **VLAN 50 (`192.168.50.68`)**, fed by a zero-hardware **Linux `tc mirred` software mirror** of Blip’s (OPNsense) VLAN interfaces via a Proxmox lifecycle hookscript, and published behind Tantrum’s Caddy reverse proxy at **`https://ntopng.internal.quangsumi.dev`**.

---

## 1. Architecture & Packet Flow

```text
  VLANs 20–95 (Home, K3s, Admin, MITM, Obs, AI, Shared, Storage, Tailscale, Cloudflared)
          │
          ▼
  ┌─────────────────────────────────────────────────────────────────────┐
  │  Endgame (Proxmox Host)                                             │
  │                                                                     │
  │  vmbr0 ──► tap107i1..tap107i10 ──► Blip (OPNsense, VM 107) ──► WAN  │
  │                    │                                                │
  │                    │  Linux `tc mirred` (ingress + egress copy)     │
  │                    │  attached automatically on CT 116 post-start   │
  │                    │  removed automatically on CT 116 post-stop     │
  │                    ▼                                                │
  │             [ veth116i1 ]                                           │
  │                    │                                                │
  │                    ▼                                                │
  │  ┌───────────────────────────────────────────────────────────────┐  │
  │  │  ntopng1 (Proxmox LXC CT 116, outside HA, onboot: 0)          │  │
  │  │  1 vCPU · 1 GB RAM · 2 GB Swap · 8 GB local-ssd (Debian 13)   │  │
  │  │                                                               │  │
  │  │  eth1 (no IP, promisc) ──► ntopng Community (nDPI, -i eth1)   │  │
  │  │                            ├─ local redis-server (127.0.0.1)  │  │
  │  │                            └─ Web UI on eth0:3000             │  │
  │  │  eth0 (VLAN 50): 192.168.50.68/24                             │  │
  │  └──────────────────────────┬────────────────────────────────────┘  │
  └─────────────────────────────┼───────────────────────────────────────┘
                                │ HTTP :3000 (same VLAN 50 L2)
                                ▼
  ┌─────────────────────────────────────────────────────────────────────┐
  │  Tantrum Caddy Proxy (192.168.50.66)                                │
  │  https://ntopng.internal.quangsumi.dev (Let's Encrypt DNS-01)       │
  │  (Returns HTTP 502 cleanly whenever CT 116 is powered off)          │
  └─────────────────────────────────────────────────────────────────────┘
```

### Why This Design?
- **Zero load on Blip (OPNsense):** Blip stays minimal (`1 vCPU / 1 GB RAM`) with no IDS/DPI plugins, no reboot, and no routing changes.
- **Zero overhead when off:** `CT 116` has `onboot: 0` and sits **outside Proxmox HA**. When stopped, the `post-stop` hookscript removes every `tc clsact` qdisc from Blip’s tap interfaces (`0%` CPU/RAM/network overhead).
- **Bypasses Community Edition’s 8-interface limit:** All 10 of Blip’s VLAN interfaces (`tap107i1`–`tap107i10`) mirror into a **single** capture interface (`eth1`), while skipping `tap107i0` (WAN) so traffic is seen with real pre-NAT local IPs (`192.168.x.y`) and never double-counted.
- **Read-only passive sink:** `eth1` has **no IP address** and **no gateway**, so `ntopng1` can never inject traffic or disrupt routing.

---

## 2. Container & Network Specifications

| Property | Value |
| :--- | :--- |
| **CT ID / Hostname** | `CT 116` / `ntopng1` |
| **Proxmox Node** | `endgame` (must be co-located with Blip `VM 107` for `tc` mirror) |
| **Template / OS** | `debian-13-standard` (Debian 13 Trixie, unprivileged, `nesting=1`) |
| **Software Versions** | `ntopng 7.0` Community (`packages.ntop.org/apt-stable/trixie`), `nDPI 6.0`, local `redis-server` |
| **Resources** | `1 vCPU`, `1024 MB` RAM, `2048 MB` Swap, `8 GB` rootfs on `local-ssd` |
| **HA / Boot** | Outside HA · `onboot: 0` (start/stop on demand) |
| **Management NIC (`eth0`)** | VLAN 50 (`192.168.50.68/24`, gw `192.168.50.1`, DNS `192.168.40.1`) |
| **Capture NIC (`eth1`)** | `vmbr0`, unnumbered (no IP), `firewall=0`, promiscuous mode |
| **Web UI (HTTPS)** | `https://ntopng.internal.quangsumi.dev` (via Tantrum Caddy, Let’s Encrypt DNS-01) |
| **Web UI (Direct)** | `http://192.168.50.68:3000` (`ntopng.lab:3000` if mapped to `.68`) |
| **Grafana Links** | Top nav bar on `07 · Network` and `08 · Traffic Profile` (`ntopng UI`) |
| **Default First Login** | `admin` / `admin` (prompts to change password on first login) |

---

## 3. Configuration Details

### A. Proxmox Auto-Mirror Hookscript
Installed identically on **both** Proxmox nodes (`endgame` and `deepsix`) so `CT 116` can migrate cleanly if Blip ever moves:

- **Path:** `/var/lib/vz/snippets/ntopng-mirror.sh` (`chmod 0755`)
- **Storage requirement:** `snippets` enabled on `local` storage (`pvesm set local --content ...,snippets`)
- **Attached to CT 116:** `pct set 116 --hookscript local:snippets/ntopng-mirror.sh`
- **Behavior:**
  - **`post-start`:** Brings host `veth116i1` and container `eth1` up in `promisc` mode, then attaches `tc qdisc add dev tap107i<1..10> clsact` and `ingress` + `egress` `matchall action mirred egress mirror dev veth116i1`. If Blip (`VM 107`) is not on the local node, logs a notice and exits `0` (fail-open).
  - **`post-stop`:** Runs `tc qdisc del dev tap107i<1..10> clsact` across all Blip VLAN interfaces.

### B. `ntopng` Configuration Inside `CT 116`
- **Config file:** `/etc/ntopng/ntopng.conf`
  ```conf
  -G=/var/run/ntopng.pid
  --community
  -i=eth1
  -w=3000
  -m="192.168.20.0/24,192.168.30.0/24,192.168.31.0/24,192.168.40.0/24,192.168.44.0/24,192.168.50.0/24,192.168.60.0/24,192.168.70.0/24,192.168.80.0/24,192.168.90.0/24,192.168.95.0/24"
  --dns-mode=1
  -B="not (host 192.168.50.68 and port 3000)"
  -x=8192
  -X=32768
  ```
- **Systemd drop-in:** `/etc/systemd/system/ntopng.service.d/10-eth1-promisc.conf` runs `ip link set eth1 up promisc on` and disables GRO/GSO/TSO offloads (`ethtool -K eth1 gro off gso off tso off`) via `ExecStartPre` before `ntopng` starts.
- **Local Redis:** Dedicated `redis-server` inside `CT 116` (~20 MB RAM) so `ntopng` stays self-contained and does not touch Fusion’s mTLS Redis.
- **IPv4 APT config:** `/etc/apt/apt.conf.d/99force-ipv4` prevents Debian `apt` from hanging on unreachable IPv6 addresses on VLAN 50.

### C. Tantrum Reverse Proxy & Inventory (`Quangsumi/tantrum-monitoring`)
- **Caddy (`apps/proxy/config/Caddyfile`):** Serves `https://ntopng.internal.quangsumi.dev` with Let’s Encrypt Cloudflare DNS-01 TLS → `reverse_proxy 192.168.50.68:3000`.
- **Inventory (`homelab-inventory.yaml`):** Maps `192.168.50.68 → ntopng1` for OTel NetFlow/filterlog/Unbound enrichment (without a Prometheus scrape target, since `CT 116` is intentionally off most of the time).
- **OPNsense (Blip) Prerequisites:**
  - **Unbound Host Override:** `ntopng.internal.quangsumi.dev` → `192.168.50.66` (Tantrum Caddy). *(Optional: `ntopng.lab` → `192.168.50.68` for direct access.)*
  - **VLAN 50 Firewall Rule:** Outbound TCP `80, 443` from `192.168.50.68` to WAN is only required during `apt` installs/upgrades; it can be disabled afterward for stricter isolation.

---

## 4. Day-to-Day Operations

### Start / Stop On Demand (Proxmox UI or SSH on Endgame)
```bash
# Start ntopng1 (automatically attaches tc mirror on tap107i1..10)
pct start 116

# Stop ntopng1 (automatically removes all tc mirror rules -> 0% overhead)
pct stop 116
```

### Verify Live Mirror & Service Health
```bash
# On Endgame: confirm 10 Blip VLAN interfaces are mirrored
tc qdisc show | grep -E "clsact.*tap107i"
tc filter show dev tap107i3 ingress

# Confirm mirrored packets are flowing into CT 116 eth1 with 0 drops
pct exec 116 -- ip -s link show eth1

# Confirm ntopng + redis are healthy and check RAM usage
pct exec 116 -- bash -c "systemctl is-active redis-server ntopng && free -m"
```

### What If Blip (VM 107) Reboots or Fails Over to Deep Six?
1. **If Blip reboots on the same node while `CT 116` is running:** Blip’s `tap107i*` interfaces are recreated (clearing `tc` rules). Simply restart `CT 116` (`pct reboot 116`) to re-attach all mirrors.
2. **If Blip HA-migrates to `deepsix`:** Stop `CT 116`, migrate it to `deepsix` (the hookscript is already installed on both nodes), and start `CT 116` there.

### What `ntopng1` Sees vs Does Not See
- **Sees:** 100% of internet traffic (all VLANs ↔ WAN) and 100% of inter-VLAN traffic routed through Blip, with full nDPI app classification, TLS SNI, and DNS hostname resolution.
- **Does not see:** Intra-VLAN L2 traffic between two devices on the *same* VLAN switched directly on the physical switch (e.g., two devices on VLAN 20 talking directly to each other). K3s pod-to-pod intra-VLAN traffic is already covered separately by Cilium/Hubble (`06 · K8s Zero-Trust`).
