## Address ownership

The traefik-lan pool contains one /32, disables automatic assignment and selects the labeled kube-system/traefik-lan Service.

An elected MetalLB speaker answers ARP on VLAN 30 for the Service address. The speaker can change as nodes come and go. Keep this address excluded from dynamic DHCP and other static assignments.
