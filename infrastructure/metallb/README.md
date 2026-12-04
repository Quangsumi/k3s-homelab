# Traefik on SERVER VLAN 30

The **traefik-lan** Service shares Traefik pods with **traefik-tailscale-ha**.
MetalLB answers ARP for 192.168.30.210 on VLAN 30. Blip already routes that
connected subnet. Clients on VLAN 30 connect directly. Other VLANs enter
through Blip. All Traefik routes on the web and websecure entrypoints can be
requested by hostname, including management UIs. Application authentication
still applies. DNS records alone cannot restrict which hostnames a client sends.

## Before syncing

1. Confirm 192.168.30.210 is free in IPAM, Blip leases, reservations, VIPs and
   static assignments. Exclude it from dynamic DHCP. Check for ARP replies
   from VLAN 30 before allocation. Leave gateway and DHCP services on Blip.
2. Verify the eligible MetalLB speaker nodes have layer-2 access to VLAN 30
   through the Proxmox bridge. Check controller/speakers and existing allocations
   with the commands below. Keep the existing default-pool for legacy consumers.
   Check K3s ServiceLB is disabled on every server and no other controller claims
   unclassified LoadBalancer Services. The repo's MetalLB chart uses its default
   class handling. Tailscale watches its own class.
3. On each intended routed source interface on Blip, allow the approved sources
   to 192.168.30.210 TCP 443 and TCP 80 if HTTP redirect or HTTP-01 is needed.
   With subnet-router SNAT, use CT 103's transit address as source on its VLAN.
   A WAN port forward, Blip virtual IP, BGP session or route via CT 103 is
   unnecessary for this connected LAN address.

```sh
kubectl get svc -A -o wide
kubectl -n metallb-system get deploy,ds,pods,ipaddresspools,l2advertisements
kubectl -n kube-system get ds | grep svclb
```

## Rollout and verification

After merge, sync the existing MetalLB Application first, then the Traefik
configuration. Verify the LAN Service has external IP 192.168.30.210 and
ready backend addresses. Inspect Service events if allocation is pending.

```sh
kubectl -n kube-system get svc traefik-lan traefik-tailscale-ha -o wide
kubectl -n kube-system describe svc traefik-lan
kubectl -n kube-system get endpointslice -l kubernetes.io/service-name=traefik-lan -o wide
curl --resolve kanboard.lab:443:192.168.30.210 -I https://kanboard.lab/
```

Run the curl test on an allowed LAN client with the homelab CA trusted.
An expected sign-in redirect or application response verifies hostname routing
and TLS. Repeat over a hotspot with Tailscale connected. Verify the old proxy
independently by repeating the test against its existing tailnet IP.

For normal browsing, point the selected application A record in the LAN Pi-hole
view at 192.168.30.210. Preserve the proxy DNS answer in any view that should
use the original path. Change one app first, check its A and AAAA answers, and
complete sign-in including the auth.lab redirect. Keep Pi-hosted names pointed
at the Pi. Ingress status continues to publish the tailnet Service.

To roll back, restore the previous DNS answers and allow their TTL to expire.
Remove the LAN Service from its owning manifests and sync with deletion, then
remove the dedicated pool. Verify the original proxy path again.
