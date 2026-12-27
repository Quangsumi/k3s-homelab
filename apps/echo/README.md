# Echo — Cilium Gateway API (`dev-gw`) Demo App

Lightweight demo app in the `dev` environment (`dev-echo`) attached to the shared platform Gateway [`kube-system/dev-gw`](../../infrastructure/cilium/40-dev-gateway.yaml) on BGP VIP `192.168.31.12`.

## Quick Tests

```sh
# 1. Confirm HTTPRoute attached to kube-system/dev-gw:
kubectl -n dev-echo get httproute,po,svc
kubectl -n kube-system get gateway dev-gw

# 2. Test 80/20 weighted canary split (works by IP even before adding Unbound DNS):
for i in $(seq 1 10); do
  curl -s -H 'Host: echo.internal.quangsumi.dev' http://192.168.31.12/
done

# 3. Force 100% canary via request header + inspect Envoy-injected response headers:
curl -i -H 'Host: echo.internal.quangsumi.dev' -H 'X-Canary: always' http://192.168.31.12/

# 4. Verify Envoy L7 CiliumNetworkPolicy enforcement (POST returns 403 Access denied!):
curl -i -X POST -H 'Host: echo.internal.quangsumi.dev' http://192.168.31.12/v1

# 5. Test HTTPS once Unbound maps echo.internal.quangsumi.dev -> 192.168.31.12:
curl -i https://echo.internal.quangsumi.dev/
```
