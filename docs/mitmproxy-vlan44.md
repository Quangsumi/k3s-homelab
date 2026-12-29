# mitmproxy on VLAN 44 (`mitmproxy1`, CT 115)

> On-demand Layer 7 HTTP/HTTPS inspection proxy running in a dedicated Proxmox LXC on **VLAN 44 (`192.168.44.44`)**, with persistent Root CA and WireGuard keys backed up in **Infisical**, **Ansible** automation for zero-rotation LXC rebuilds and cert distribution, and per-VLAN toggleable transparent redirect rules on **Blip (OPNsense)**.

---

## 1. Architecture & Traffic Flows

```text
                           ┌──────────────────────────────────────────────┐
                           │        Blip (OPNsense, VM 107)               │
                           │  VLAN 44 (opt9): 192.168.44.1/24             │
                           │  Gateway: MITM_LXC_GW -> 192.168.44.44       │
                           │  Unbound: mitmproxy.lab -> 192.168.44.44     │
                           └──────┬───────────────────────────────▲───────┘
                                  │                               │
    [Mode 1: Regular :8080]       │  Client connects directly     │  Upstream HTTP/HTTPS
    Browser / FoxyProxy / CLI ────┼───────────────────────────────┤  (Internet & internal
                                  │                               │   80/443 services)
    [Mode 2: Transparent :8082]   │  OPNsense PBR toggle rule ON  │
    Any VLAN TCP 80/443 ──────────┼──► route-to 192.168.44.44     │
      (except MITM_Bypass)        │    └─► nftables redirect :8082│
                                  │                               │
    [Mode 3: WireGuard :51820]    │  Phone / Laptop WG tunnel     │
    WireGuard UDP 51820 ──────────┼───────────────────────────────┤
                                  │                               │
                                  ▼                               │
                           ┌──────────────────────────────────────┴───────┐
                           │     mitmproxy1 (Proxmox LXC CT 115, endgame) │
                           │     IP: 192.168.44.44 / mitmproxy.lab        │
                           │     mitmweb v12.3.2 (systemd: mitmweb)       │
                           │                                              │
                           │     8080/tcp  Regular HTTP(S) proxy          │
                           │     8081/tcp  Web UI (Capture tab toggles)   │
                           │     8082/tcp  Transparent proxy (nftables)   │
                           │     51820/udp WireGuard userspace VPN        │
                           │                                              │
                           │     /etc/mitmproxy/mitmproxy-ca.pem (0600)   │
                           │     /etc/mitmproxy/wireguard.conf   (0600)   │
                           └──────────────────────────────────────────────┘
                                                  ▲
                                                  │ Ansible restore on rebuild
                                                  │ (no CA rotation needed!)
                           ┌──────────────────────┴───────────────────────┐
                           │  Infisical (infisical.internal.quangsumi.dev)│
                           │  project: homelab | env: shared              │
                           │   /mitmproxy/MITMPROXY_CA_CRT                │
                           │   /mitmproxy/MITMPROXY_CA_KEY                │
                           │   /mitmproxy/WIREGUARD_CONF                  │
                           │   /mitmproxy/WEB_PASSWORD                    │
                           └──────────────────────────────────────────────┘
```

---

## 2. Port Matrix & Live Capture Tab

All 3 capture listeners run under a single `mitmweb` instance and can be toggled ON/OFF live from the **Capture** tab in the Web UI (`http://mitmproxy.lab:8081`):

| Port | Proto | Mode | Use Case | Who Can Reach It |
| :--- | :--- | :--- | :--- | :--- |
| `8080` | TCP | `regular@8080` | Explicit proxy (FoxyProxy, Edge/Chrome, `curl`, Node, Python) | All VLANs (20–95) |
| `8082` | TCP | `transparent@8082` | Transparent proxy fed by OPNsense PBR + LXC `nftables` redirect (`80,443` → `:8082`) | Redirected via Blip toggle rules |
| `51820` | UDP | `wireguard@51820` | Userspace WireGuard VPN (forces apps that ignore proxy settings on phones/laptops) | All VLANs (20–95) |
| `8081` | TCP | Web UI | Inspect, search, pause/intercept, edit, replay flows; toggle modes; view WireGuard QR | Admin (`opt2`), Valkyrie (`opt4`), Tailscale (`opt7`) |

---

> **Tips for transparent mode:**
> - **Why `MITM_Bypass` is required (`Admin_Portals`, `Admin_PVE`, `MITM_Proxy`):** Transparent redirect grabs all port `80`/`443` traffic indiscriminately. Excluding `MITM_Bypass` prevents 3 problems:
>   1. **Locking yourself out (OPNsense & Proxmox):** If `mitmweb` crashes or stops while transparent redirect is ON, trying to open OPNsense or Proxmox Web UI to turn the rule off would get hijacked into the dead proxy.
>   2. **Breaking `mitmweb` itself (`MITM_Proxy`):** Redirecting traffic destined for `192.168.44.44` back into `192.168.44.44` can cause a loop or block access to the `mitmweb` UI.
>   3. **Security / noise:** Keeps OPNsense and Proxmox admin sessions and passwords out of `mitmweb` logs.
> - **HTTP/3 (QUIC / UDP 443):** Browsers that negotiate QUIC over UDP 443 bypass TCP transparent redirect. Either disable QUIC in your test browser (`edge://flags/#enable-quic` → Disabled) or use **Regular (:8080)** / **WireGuard (:51820)** mode.
> - **Certificate Pinning:** Apps with pinned certificates (Discord, OneDrive, banking apps) will refuse `mitmproxy`'s cert while transparent mode is ON. Turn the toggle OFF when finished, or add pinned domains to `--ignore-hosts` in `mitmweb`.

---

## 3. Infisical Secret Management & Zero-Rotation Rebuilds

Because `mitmproxy`'s Root CA keypair and WireGuard server key are stored in **Infisical** (`https://infisical.internal.quangsumi.dev`, project `homelab`, environment `shared`, folder `/mitmproxy`), **recreating CT 115 from scratch does not rotate any key or require reinstalling certificates on previously trusted devices**.

---

## 4. Distributing the Public CA Certificate

### Windows / Edge (Laptop)

1. Download `pki/public/mitmproxy-ca.crt` (or visit `http://mitm.it` while connected through `192.168.44.44:8080`).
2. Double-click `mitmproxy-ca.crt` → **Install Certificate** → **Current User** → **Place all certificates in the following store** → **Trusted Root Certification Authorities**.
3. For on-demand browser capture, install **FoxyProxy** in Edge/Chrome pointing to `192.168.44.44:8080` (or `mitmproxy.lab:8080`), or launch an isolated Edge window:
   ```powershell
   Start-Process msedge -ArgumentList "--proxy-server=http://192.168.44.44:8080", "--user-data-dir=$env:TEMP\edge-mitm"
   ```

### iPhone / Android (WireGuard Mode — Best for Mobile Apps)

1. Open `http://mitmproxy.lab:8081` → click the **Capture** tab → expand **WireGuard** to show the QR code.
2. Scan the QR code in the **WireGuard** mobile app and turn the tunnel **ON**.
3. Open `http://mitm.it` in Safari (iOS) or Chrome (Android) to install the CA profile:
   - **iOS:** Install profile in *Settings → General → VPN & Device Management*, then enable full trust in *Settings → General → About → Certificate Trust Settings*.
   - **Android:** Install under *Settings → Security → Encryption & credentials → Install a certificate → CA certificate*.
4. Toggle WireGuard **OFF** whenever you're done inspecting.

### Local CLI / Dev Tools (`curl`, Python, Node)

```bash
export HTTP_PROXY=http://mitmproxy.lab:8080
export HTTPS_PROXY=http://mitmproxy.lab:8080
export SSL_CERT_FILE=/usr/local/share/ca-certificates/mitmproxy-ca.crt
export NODE_EXTRA_CA_CERTS=/usr/local/share/ca-certificates/mitmproxy-ca.crt
```
