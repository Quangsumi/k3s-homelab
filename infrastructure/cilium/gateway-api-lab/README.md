# Cilium Gateway API Sandbox (`192.168.31.12`)

Runs alongside Traefik (`192.168.31.10`) with zero impact on existing apps so you can compare Kubernetes **Gateway API** (`Gateway` + `HTTPRoute` backed by `cilium-envoy`) directly against legacy `Ingress` + Traefik CRDs.

## How It Connects to Your Existing Stack

```text
LAN / Browser
   │  gw-lab.internal.quangsumi.dev -> 192.168.31.12 (BGP /32 via Blip)
   ▼
Cilium BGP VIP (192.168.31.12, externalTrafficPolicy: Local)
   │  TLS terminated directly by cilium-envoy (cert mirrored into cilium-secrets)
   ▼
Gateway `cilium-lab` ──► HTTPRoute `echo-lab`
                           ├── Header `X-Canary: always`  ──► 100% echo-v2
                           ├── Path `/v1`                 ──► 100% echo-v1
                           ├── Path `/v2`                 ──► 100% echo-v2
                           └── Path `/`                   ──► 80% echo-v1 / 20% echo-v2
```

## Optional Blip Unbound DNS Override

Add a single host override in Blip OPNsense (`Services → Unbound DNS → Overrides`) so browsers resolve `gw-lab.internal.quangsumi.dev` directly to `192.168.31.12` (every other `*.internal.quangsumi.dev` host stays on Traefik `192.168.31.10`):

- Host: `gw-lab`, Domain: `internal.quangsumi.dev`, IP: `192.168.31.12`

## Quick Hands-On Tests (After Syncing `cilium`)

```sh
# 1. Confirm Gateway programmed & BGP VIP 192.168.31.12 advertised to Blip:
kubectl -n gateway-api-lab get gateway,httproute,svc,cert
kubectl -n kube-system exec ds/cilium -- cilium-dbg bgp routes available ipv4 unicast

# 2. Test 80/20 weighted canary split immediately by IP (even before Unbound DNS):
for i in $(seq 1 10); do
  curl -s -H 'Host: gw-lab.internal.quangsumi.dev' http://192.168.31.12/
done

# 3. Force 100% canary via request header + inspect Envoy-injected response headers:
curl -i -H 'Host: gw-lab.internal.quangsumi.dev' -H 'X-Canary: always' http://192.168.31.12/

# 4. Test L7 CiliumNetworkPolicy enforcement (POST returns 403 Access denied from Envoy!):
curl -i -X POST -H 'Host: gw-lab.internal.quangsumi.dev' http://192.168.31.12/v1

# 5. Test HTTPS once cert-manager issues gw-lab-tls (mirrored into cilium-secrets):
kubectl -n cilium-secrets get secret
curl -i https://gw-lab.internal.quangsumi.dev/
```
