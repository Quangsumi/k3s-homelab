```
helm repo add metallb https://metallb.github.io/metallb
helm repo update
helm install metallb metallb/metallb --namespace metallb-system --create-namespace

kubectl apply -k .
```

# force advertisement on stable nodes only
```
1/ add node selector to 10-l2advertisement.yaml

nodeSelectors:
    - matchLabels:
        kubernetes.io/hostname: rpivn

2/ delete all pods, force re-create pods again

-> result: advertisement will only happen at node rpivn

```

# LAN ingress for the K3s cluster

Traefik exposed 2 services: 1 LB for MetalLB and 1 normal ClusterIP service for Tailscale proxy. Both paths use the same application hostnames, TLS certificates and ingress routes.

```text
LAN client → Unbound (192.168.40.1) → application A record 192.168.30.210
LAN client → Blip if crossing VLANs → VLAN 30 → MetalLB-announced service IP
                                              → Traefik → application Service

Tailnet client → Tailscale proxy Service       → Traefik → application Service
```

## Address ownership

The traefik-lan pool contains one /32, disables automatic assignment and selects the labeled kube-system/traefik-lan Service. 

An elected MetalLB speaker answers ARP on VLAN 30 for the Service address. The speaker can change as nodes come and go. Keep this address excluded from dynamic DHCP and other static assignments. 
