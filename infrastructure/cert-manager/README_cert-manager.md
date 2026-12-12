# Homelab TLS / CA quick reference

### Key and certificate basics

**Each identity has a key pair: a private key and a public key. The certificate contains the public key.**

| Item | Purpose | Secret? |
|---|---|---|
| Private key (`.key`) | Creates signatures; proves possession of the matching key | **Yes** |
| Certificate (`.crt`) | Contains the public key, identity, validity dates and issuer’s signature | No |
| CA | An authority that signs certificates | Its private key is secret |
| Leaf certificate | Identifies a website or service; normally cannot issue certificates | No |

**Two signatures to distinguish:**

- **CA signs the website certificate:** endorses the website name and public key.
- **Website signs the TLS handshake:** proves the server possesses the matching website private key.

### Common certificate chain

```text
ROOT CA
├── Root private key — secret, preferably kept offline
└── Root certificate — contains ROOT public key
    Explicitly trusted by the browser/OS
          │
          │ Root private key signs the intermediate certificate
          ▼
INTERMEDIATE CA
├── Intermediate private key — secret, used for routine issuance
└── Intermediate certificate — contains INTERMEDIATE public key
    Accepted because its signature verifies back to the trusted root
          │
          │ Intermediate private key signs the website certificate
          ▼
WEBSITE / LEAF
├── Website private key — secret, used by the TLS server
└── Website certificate — contains WEBSITE public key
    Includes permitted website names, e.g. app.homelab
```

**Signing goes downward. Certificate verification goes upward.**

The browser normally explicitly trusts the **root**. An intermediate receives authority through a valid certificate signed by that root.

### Infisical → cert-manager → Traefik

```text
Homelab Root CA v2
  └─ Infisical issuing intermediate
       └─ Ingress leaf certificate

ESO → ACME enrollment Secret → cert-manager → per-ingress TLS Secret → Traefik
```

The issuing private key stays in Infisical. cert-manager keeps its ACME account
key and the leaf private key for each ingress in Kubernetes Secrets.
Traefik serves the ingress leaf and intermediate. Clients get the public
Homelab Root CA v2 from the platform trust store or a configured bundle.

The legacy `homelab-root-ca-v1-issuer` issuer and `homelab-root-ca-v1-issuer-key-pair` Secret remain for
the Coder workspace wildcard. See [Infisical ACME](infisical-acme/README.md)
for enrollment and [PKI distribution](../../pki/README.md) for trust.

### Browser connection flow

```text
Browser opens https://app.homelab
          │
          ▼
Traefik presents the website certificate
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

**The root endorses the website’s identity. The website private key proves the server owns that identity.**

### Deploy cert-manager

The [Argo CD application](argocd-app.yaml) installs cert-manager and
trust-manager and applies this directory's Kustomization.

### `pathlen`: certificate setting, not key setting

| Setting | Meaning |
|---|---|
| Intermediate `CA:TRUE, pathlen:0` | Can issue leaf certificates; valid paths cannot contain another intermediate below it |
| CA `CA:TRUE, pathlen:1` | Allows one intermediate level below it |
| Leaf `CA:FALSE` | Is not a certificate authority |

For the stronger design:

```text
Root certificate:         CA:TRUE, pathlen:1
                          Documents the intended one-intermediate depth*

Intermediate certificate: CA:TRUE, pathlen:0
                          Issues leaves, with no further intermediate level

Website certificate:      CA:FALSE
```

`pathlen` limits **CA depth**, not the number of website certificates or permitted domain names. It constrains certificate validation; it does not physically prevent a key from signing data.

*Trust-anchor handling varies: do not rely solely on a root certificate’s `pathlen` being enforced. Put the required constraint on the intermediate certificate.* [RFC 5280](https://www.rfc-editor.org/rfc/rfc5280.html#section-4.2.1.9)
