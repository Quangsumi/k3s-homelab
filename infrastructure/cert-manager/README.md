## Infisical ACME

```text
cert-manager -> Infisical ACME -> intermediate CA signs website certificate
     |
     v
Website TLS Secret -> Traefik
```

### HTTP-01

```text
Infisical -> http://<website>/.well-known/acme-challenge/<token>
          -> Traefik :80 -> cert-manager solver
```

> Infisical and cert-manager must resolve the hostname and reach port 80 on Traefik. Blip permits TCP 80 from Fusion to Traefik. Solver priority 10000 takes precedence over redirect priority 1000.

## Common certificate chain

**Signing goes downward. Certificate verification goes upward.**

```text
ROOT CA
├── Root private key
└── Root certificate — Explicitly trusted by browser/OS
          │
          │ Root private key signs intermediate certificate
          ▼
INTERMEDIATE CA
├── Intermediate private key
└── Intermediate certificate — Accepted because its signature verifies back to the trusted root
          │
          │ Intermediate private key signs website certificate
          ▼
WEBSITE / LEAF
├── Website private key — secret, used by the TLS server
└── Website certificate — contains WEBSITE public key
    Includes permitted website names, e.g. app.homelab
```

## `pathlen`: certificate setting, not key setting

| Setting | Meaning |
|---|---|
| Root `CA:TRUE, pathlen:1` | Allows one intermediate level below it |
| Intermediate `CA:TRUE, pathlen:0` | Can issue leaf certificates; cannot contain another intermediate below it |
| Leaf `CA:FALSE` | Is not a certificate authority |

## Browser connection flow

**Two signatures to distinguish:**

- **CA signs the website certificate:** endorses the website name and public key.
- **Website signs the TLS handshake:** proves the server possesses the matching website private key.

**The root endorses the website’s identity. The website private key proves the server owns that identity.**

```text
Browser opens https://app.homelab
          │
          ▼
Traefik presents the website leaf certificate
          │
          ▼
Browser checks:
├── Website name matches
├── Certificate dates are valid
├── Certificate signature verifies using the trusted root public key
└── Other applicable security checks pass
          │
          ▼
Traefik signs handshake proof using WEBSITE tls.key
          │
          ▼
Browser verifies proof using WEBSITE public key inside tls.crt
          │
          ▼
TLS handshake completes
Session keys encrypt HTTP traffic
```
