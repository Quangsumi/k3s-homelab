# Traefik LAN ingress

LAN clients connect to Traefik at `192.168.30.210` on VLAN 30. Unbound
returns that address for LAN application names. Blip routes requests from
other VLANs to the same endpoint. The Tailscale Service reaches the same
Traefik pods through a separate LoadBalancer class. Both paths use the
application hostname for TLS and route selection.

The `traefik-lan` pool contains one /32 and opts out of automatic
assignment. The `traefik-lan` Service explicitly requests the address.
An elected MetalLB speaker announces it by ARP. Keep `192.168.30.210`
outside DHCP allocation and static assignments.

The MetalLB Helm values and the Traefik LAN Service use the same
`metallb.io/lan` class. This gives MetalLB ownership of the LAN Service
while K3s ServiceLB is enabled. The in-cluster Tailscale Service uses its
own class. Kubernetes treats the LoadBalancer class as immutable, so an
existing LAN Service with a different or unset class needs recreation
during a maintenance window.

To trace a request, check the Unbound answer, Blip's routed policy, the
MetalLB Service L2 status, and the Traefik Service's EndpointSlices. Then
test the application's hostname and certificate from the client VLAN.
A client allowed to reach Traefik can request any hostname served by
that listener. Application policy governs access to the route.
