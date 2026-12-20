# Infisical ACME

```text
cert-manager -> Infisical ACME -> intermediate CA signs website certificate
     |
     v
Website TLS Secret -> Traefik
```

This base contains the enrollment ExternalSecret and `ClusterIssuer/homelab-root-ca-v2-issuer`. The parent Kustomization deploys the issuer and enrollment secret. The canary is a separate base.

## Configuration

- Infisical application: `homelab-kubernetes`; profile: `homelab-kubernetes-acme`.
- CA: Homelab v2 intermediate; profile TTL: 30 days.
- Working website configuration: RSA-2048, Digital Signature, Server Auth (`cert-manager.io/usages: "digital signature,server auth"` on Ingresses and explicit `spec.usages` on `Certificate` resources so RSA requests omit legacy Key Encipherment). The policy must permit these usages and each requested DNS name.
- Directory URL and EAB KID: `05-cluster-issuer.yaml`; copy from the application's ACME enrollment UI.
- EAB HMAC: Secrets Management project `k3s-j0tn`, environment `dev`, `/tls/INFISICAL_ACME_EAB_HMAC_KEY` -> Secret `infisical-acme-eab`, key `hmacKey`.
- Keep the HMAC's unpadded base64url value; do not encode it again.
- `spec.acme.caBundle`: Homelab Root CA v2 for **infisical.lab HTTPS**. See [trust maintenance](../../../pki/README.md#kubernetes-distribution).

CA private keys stay in Infisical Certificate Manager. ESO copies the enrollment credential. Keep the legacy `homelab-root-ca-v1-issuer` signer until migration and rollback requirements are resolved.

## HTTP-01

```text
Infisical -> http://<website>/.well-known/acme-challenge/<token>
          -> Traefik :80 -> cert-manager solver
```

For an enrollment that enforces HTTP-01, Infisical and cert-manager must resolve the hostname and reach port 80 on Traefik. Blip permits TCP 80 from Fusion (192.168.70.164) to the Traefik LAN VIP (192.168.30.210) for this check. Confirm Infisical can validate the private addresses used by the lab. Solver priority 10000 takes precedence over redirect priority 1000. The Coder workspace wildcard still uses the legacy issuer.

## Render and inspect

Repository root:

```bash
kubectl kustomize infrastructure/cert-manager/infisical-acme
kubectl kustomize infrastructure/cert-manager/infisical-acme/canary
kubectl -n cert-manager get externalsecret infisical-acme-eab
kubectl get clusterissuer homelab-root-ca-v2-issuer
kubectl -n cert-manager get certificate infisical-acme-canary
kubectl -n cert-manager get certificaterequest,order,challenge
```

Wait for the ESO store and enrollment Secret before checking the ACME issuer. With Traefik HTTP routing ready, request the canary and check the served certificate chain. Verify the certificate actually served as well as Certificate readiness. Keep website Secret names unchanged; deleting them is unnecessary for an issuer migration.

Keep Caddy's HTTPS for Infisical independent of this issuing path. Back up Infisical's database and original `ENCRYPTION_KEY` together for recovery.
