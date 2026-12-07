# Proxmox routes through Traefik

Endgame and Deep Six use the management VLAN endpoints
`192.168.40.10` and `192.168.40.11`. Traefik connects to their HTTPS
APIs on port 8006 and verifies Homelab Root CA v2 and the respective
`endgame.host.lab` or `deepsix.host.lab` certificate name.
The front doors stay at `endgame.lab` and `deepsix.lab`.

Apply the namespace before syncing cert-manager so trust-manager can
publish `proxmox-backend-trust` there. Wait for that ConfigMap before
applying this directory. Both SSH routes continue to use the Tailscale
service's TCP ports.

Blip permits TCP 22 and 8006 from the Traefik control-plane hosts on
VLAN 30 to only these two Proxmox management IPs on VLAN 40. When a
control-plane address changes, update the `Traefik_Control_Planes` alias.
