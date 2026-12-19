```yaml
# After apply this ingress, tailscale will give this service a tailscale domain
# 
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: ingress-kuma
  namespace: uptime-kuma
  annotations:
    # "false" (default): access through the tailscle-only domain
    # "true": access through the tailscale public domain
    tailscale.com/funnel: "true"
spec:
  ingressClassName: tailscale
  defaultBackend:
    service:
      name: uptime-kuma
      port:
        number: 80
  tls:
    - hosts:
        - uptime-kuma
```

# Clients -> Tailscale as LB -> Traefik as ClusterIP
```
Standalone:
Client -> 1 Tailscale proxy pod -> Traefik Service -> Traefik pods

ProxyGroup:
Client -> Tailscale Service VIP (virtual IP) -> one of several proxy pods -> Traefik Service -> Traefik pods
```

```sh
# 1/ HA ingress proxies. Run multiple proxy replicas with ProxyGroup.
k apply -f 05-traefik-ingress-proxies.yaml

# 2/ Run Tailscale as LB & bind with ProxyGroup to run multiple replicas for HA
k apply -f 10-traefik-tailscale-service.yaml

# 3/ Config Traefik as ClusterIP
# THIS NO LONGER NEEDED AS TRAEFIK NOW MOVE TO ArgoCD managed. Refere to ../traefik/
# If Control Plane use this config, it will override with ArgoCD one, 
# so remove this file or choose either one
sudo nano /var/lib/rancher/k3s/server/manifests/traefik-config.yaml
```
