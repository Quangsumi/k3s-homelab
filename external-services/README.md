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

The current Blip policy blocks these backend connections from VLAN 30.
Use `https://endgame.host.lab:8006` or `https://deepsix.host.lab:8006`
from a network with management access.
