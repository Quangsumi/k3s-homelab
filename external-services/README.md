# Proxmox routes through Traefik

`endgame.lab` and `deepsix.lab` are the names clients use through Traefik.
`endgame.host.lab` and `deepsix.host.lab` identify the Proxmox management
endpoints and are the names Traefik verifies on the upstream certificates.

## Network path

```mermaid
flowchart TD
    LAN["LAN browser"]
    TAIL["Tailnet browser or SSH client"]
    VIP["LAN VIP 192.168.30.210<br/>MetalLB speaker answers ARP on VLAN 30"]
    LAN_SVC["Service kube-system/traefik-lan<br/>type LoadBalancer, class metallb.io/lan<br/>TCP 443 targets websecure"]
    TS_VIP["Tailscale Service VIP 100.85.79.219"]
    PROXY["Pod from StatefulSet tailscale/traefik-ingress-proxies<br/>managed through the Tailscale ProxyGroup"]
    TS_SVC["Service kube-system/traefik-tailscale-ha<br/>type LoadBalancer, class tailscale<br/>TCP 443, 22, 2222"]
    TRAEFIK["Traefik Pod from DaemonSet kube-system/traefik<br/>Backend traffic exits via its node on VLAN 30"]
    BLIP["Blip routes VLAN 30 to management VLAN 40<br/>Current policy blocks these backend connections"]
    DEEP["Deep Six Proxmox host<br/>192.168.40.11"]
    END["Endgame Proxmox host<br/>192.168.40.10"]

    LAN -->|HTTPS 443| VIP
    VIP --> LAN_SVC
    LAN_SVC -->|websecure 8443| TRAEFIK
    TAIL -->|HTTPS 443 or SSH 22 or 2222| TS_VIP
    TS_VIP --> PROXY
    PROXY -->|Service ClusterIP| TS_SVC
    TS_SVC -->|websecure 8443 or SSH 2222 or 2223| TRAEFIK
    TRAEFIK -->|Opens a backend connection on TCP 8006 or 22| BLIP
    BLIP --> DEEP
    BLIP --> END
```

| Client address | Front door | Traefik entryPoint and Pod port | Proxmox destination |
| --- | --- | --- | --- |
| `https://deepsix.lab` | LAN or tailnet TCP 443 | `websecure` TCP 8443 | HTTPS `192.168.40.11:8006` |
| `https://endgame.lab` | LAN or tailnet TCP 443 | `websecure` TCP 8443 | HTTPS `192.168.40.10:8006` |
| `ssh -p 22 deepsix.lab` | Tailnet TCP 22 | `ssh-deepsix` TCP 2222 | SSH `192.168.40.11:22` |
| `ssh -p 2222 endgame.lab` | Tailnet TCP 2222 | `ssh-endgame` TCP 2223 | SSH `192.168.40.10:22` |

For SSH, use the tailnet VIP if DNS returns both addresses. The LAN
`Service/traefik-lan` exposes only TCP 80 and 443. Both front-door Services
use Pod label selectors to find Traefik. Under the current Blip policy,
the two proxied HTTPS routes return HTTP 504. Direct access from the
management network uses `https://deepsix.host.lab:8006` or
`https://endgame.host.lab:8006`.

## Route objects and backend discovery

The arrows below show references and discovery in the `external-services`
Namespace. The manifests are ordered from the entry routes through the
backend address, with the HTTPS transport settings last.

```mermaid
flowchart LR
    DI["Ingress/deepsix<br/>Host deepsix.lab, path /"]
    DT["IngressRouteTCP/deepsix-ssh<br/>entryPoint ssh-deepsix"]
    DS["Service/deepsix<br/>ClusterIP without a selector"]
    DE["EndpointSlice/deepsix<br/>192.168.40.11"]
    EI["Ingress/endgame<br/>Host endgame.lab, path /"]
    ET["IngressRouteTCP/endgame-ssh<br/>entryPoint ssh-endgame"]
    ES["Service/endgame<br/>ClusterIP without a selector"]
    EE["EndpointSlice/endgame<br/>192.168.40.10"]

    DI -->|backend port name https| DS
    DT -->|backend port 22| DS
    DS -->|matches kubernetes.io/service-name label| DE
    EI -->|backend port name https| ES
    ET -->|backend port 22| ES
    ES -->|matches kubernetes.io/service-name label| EE
```

Each manually maintained EndpointSlice lists its Proxmox host's IP and two
named ports, `https` on TCP 8006 and `ssh` on TCP 22. Traefik reads the
selectorless Service and its EndpointSlice to resolve the backend IP and
port. With the current Traefik settings, the Traefik Pod dials that external
endpoint directly. [Kubernetes Services without selectors](https://kubernetes.io/docs/concepts/services-networking/service/#services-without-selectors) · [Traefik backend selection](https://doc.traefik.io/traefik/reference/routing-configuration/kubernetes/ingress/#on-service)

## TLS on the two HTTPS connections

```mermaid
flowchart TD
    subgraph CLIENT["Browser to Traefik"]
        I["Ingress/deepsix or Ingress/endgame"]
        CI["ClusterIssuer/homelab-root-ca-v2-issuer"]
        CERT["Certificate/deepsix-lab-tls or Certificate/endgame-lab-tls"]
        SECRET["Secret/deepsix-lab-tls or Secret/endgame-lab-tls<br/>Serving certificate, chain, and private key"]
        I -->|cert-manager annotation leads ingress-shim to create| CERT
        CERT -->|requests issuance from| CI
        CERT -->|cert-manager stores issued material in| SECRET
        I -->|spec.tls.secretName tells Traefik which Secret to serve| SECRET
    end
    subgraph BACKEND["Traefik to Proxmox"]
        S["Service/deepsix or Service/endgame"]
        ST["ServersTransport/deepsix or ServersTransport/endgame<br/>serverName is the matching .host.lab name"]
        SOURCE["ConfigMap cert-manager/homelab-root-v2<br/>public Homelab Root CA v2"]
        BUNDLE["Bundle/proxmox-backend-trust<br/>cluster-scoped trust-manager resource"]
        TRUST["ConfigMap external-services/proxmox-backend-trust<br/>ca.crt"]
        S -->|Traefik service.serverstransport annotation| ST
        ST -->|spec.rootCAs references| TRUST
        BUNDLE -->|reads ca.crt| SOURCE
        BUNDLE -->|trust-manager publishes ca.crt| TRUST
    end
```

The previous ServersTransport used `insecureSkipVerify: true`, so Traefik
could open HTTPS to Proxmox without validating its certificate chain or
hostname. The current ServersTransport validates both. The Bundle distributes
the existing public Homelab Root CA v2 to the namespace where the transport
reads it. The Bundle contains only the public root certificate. The SSH
client performs its own host key verification through the TCP route.

For a fresh deployment, apply `Namespace/external-services` before syncing
the cert-manager application. Wait for trust-manager to publish
`ConfigMap/external-services/proxmox-backend-trust` before applying the routes.
