## Network path

| Client address | Front door | Traefik entryPoint and Pod port | Proxmox destination |
| --- | --- | --- | --- |
| `https://deepsix.lab` | LAN or tailnet TCP 443 | `websecure` TCP 8443 | HTTPS `192.168.40.11:8006` |
| `https://endgame.lab` | LAN or tailnet TCP 443 | `websecure` TCP 8443 | HTTPS `192.168.40.10:8006` |
| `ssh -p 22 deepsix.lab` | Tailnet TCP 22 | `ssh-deepsix` TCP 2222 | SSH `192.168.40.11:22` |
| `ssh -p 2222 endgame.lab` | Tailnet TCP 2222 | `ssh-endgame` TCP 2223 | SSH `192.168.40.10:22` |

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



## Route objects and backend discovery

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
