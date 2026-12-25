> [!NOTE]
> **Retired / Reference Only:** MetalLB L2 was replaced by **Cilium BGPv2 + Blip OPNsense (`os-frr`)** (see `infrastructure/cilium/`). `argocd/envs/shared/metallb.yaml` is commented out in `argocd/envs/shared/kustomization.yaml`, and these manifests are retained here as reference/learning material.

# LAN ingress for the K3s cluster

Traefik exposed 2 services: 1 LB for MetalLB and 1 normal ClusterIP service for Tailscale proxy. Both paths use the same application hostnames, TLS certificates and ingress routes.

```text
LAN client → Unbound (192.168.40.1) → application A record 192.168.30.210
LAN client → Blip if crossing VLANs → VLAN 30 → MetalLB-announced service IP
                                              → Traefik → application Service

Tailnet client → Tailscale proxy Service       → Traefik → application Service
```

# MetalLB LAN ingress

Argo CD Application sets the `metallb.io/lan` class for both controller and speakers. 
Keep that class aligned with `traefik-lan`. 
An unconfigured controller ignores the classed Service.

Controller runs 1 replica on a control-plane and also serves the admission webhooks. 

Speakers run once per worker, in Layer 2 mode, and advertise the reserved `192.168.30.210/32` on VLAN 30. 

Traefik runs on the control plane. The LAN Service uses `externalTrafficPolicy: Cluster` so a worker speaker can forward to
control-plane Traefik endpoints.

Keep at least one eligible worker on VLAN 30 for LAN ingress. This cluster uses ARP and has no BGP peers, so the FRR-K8s subchart is disabled.

The Tailscale Service provides a separate tailnet path.
