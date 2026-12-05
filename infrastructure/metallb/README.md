# LAN ingress for the K3s cluster

LAN clients reach Traefik at **192.168.30.210** on the K3s network (VLAN 30). A second Kubernetes Service exposes the same Traefik pods through Tailscale. Both paths use the same application hostnames, TLS certificates and ingress routes.

```text
LAN client → Unbound (192.168.40.1) → application A record 192.168.30.210
LAN client → Blip if crossing VLANs → VLAN 30 → MetalLB-announced service IP
                                              → Traefik → application Service
Tailnet client → Tailscale proxy Service       → Traefik → application Service
```

## Address ownership

The traefik-lan pool contains one /32, disables automatic assignment and selects the labeled kube-system/traefik-lan Service. An elected MetalLB speaker answers ARP on VLAN 30 for the Service address. The speaker can change as nodes come and go. Keep this address excluded from dynamic DHCP and other static assignments. Blip owns the routed subnet, while kube-vip.lab on 192.168.30.69 serves the Kubernetes API.

The shared L2Advertisement covers every configured pool. The separate default-pool still covers a legacy 192.168.63.x range. New general-purpose LoadBalancer Services can receive legacy addresses while that pool permits automatic assignment.

## Names and access

Create Unbound records for the application names served by this ingress. Check both A and AAAA answers from the consuming VLAN. Preserve separate answers for tailnet clients where required. Identity, DNS and other services hosted outside Traefik keep records for their own endpoints. Traefik continues publishing the tailnet Service in ingress status.

Blip controls which routed clients may reach the LAN Service on TCP 443 and, where required for redirects or HTTP-01, TCP 80. VLAN 30 clients reach it directly. A permitted client can request any hostname routed on the shared web or websecure entrypoint, including administrative applications. Enforce application authorization or use a separate restricted ingress for routes requiring a different audience.

## Following a request

Check the client's DNS answer, then the gateway policy and VLAN 30 ARP path, then the external IP on kube-system/traefik-lan and its ready EndpointSlices. A request using the application hostname and a trusted CA tests TLS and route selection. A successful sign-in also exercises the client's route to the OIDC issuer.
