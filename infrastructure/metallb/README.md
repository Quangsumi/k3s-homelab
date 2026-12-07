# MetalLB LAN ingress

The Argo CD Application sets the `metallb.io/lan` class for both
controller and speakers. Keep that class aligned with `traefik-lan`.
An unconfigured controller ignores the classed Service.

The controller runs one replica on a control-plane node and also serves
the admission webhooks. Speakers run once per worker, in Layer 2 mode,
and advertise the reserved `192.168.30.210/32` on VLAN 30. Traefik
runs on the control plane. The LAN Service uses
`externalTrafficPolicy: Cluster` so a worker speaker can forward to
control-plane Traefik endpoints.

Keep at least one eligible worker on VLAN 30 for LAN ingress. The
Tailscale Service provides a separate tailnet path. This cluster uses
ARP and has no BGP peers, so the FRR-K8s subchart is disabled.
