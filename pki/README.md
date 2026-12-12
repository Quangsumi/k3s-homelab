# Homelab certificate trust

The public certificates in [`public/`](public/) are the source for Kubernetes
trust-manager and the [Ansible certificate playbook](../ansible/playbooks/certificates/README.md).

| Certificate | Verifies |
| --- | --- |
| `homelab-root-v2.crt` | Infisical, Keycloak, the Caddy proxies, and lab ingress certificates issued through Infisical |
| `homelab-root-v1.crt` | Legacy lab certificates, including the Coder workspace wildcard |
| `k3s-server-ca.crt` | The native TLS endpoint at `kube-vip.lab:6443` |
| `proxmox-cluster-ca.crt` and `endgame-selfsigned.crt` | Native Proxmox API certificates retained in `bundles/proxmox-api-trust.pem`. The live Pi dashboard reaches the v2-signed API endpoints. |

Caddy and Traefik serve leaf certificates and their issuing intermediates.
Distribute the public roots to clients. The legacy `homelab-root-ca-v1-issuer` ClusterIssuer
still serves [the Coder workspace wildcard](../apps/coder/manifests/30-workspace-apps-ingress.yaml).
Keep its signing Secret and v1 trust until that wildcard is replaced.

## Kubernetes distribution

The [cert-manager base](../infrastructure/cert-manager/kustomization.yaml)
publishes the two Homelab roots in `cert-manager`. trust-manager creates the
following ConfigMaps with a `ca-bundle.pem` key.

| Bundle and ConfigMap | Contents | Readers |
| --- | --- | --- |
| `homelab-service-trust` | Homelab v2 | ESO's Infisical store, Fluent Bit, Prometheus remote write, and Traefik trace export |
| `homelab-outbound-trust` | Public default CAs and Homelab v2 | Workloads with custom outbound trust, including OIDC clients |
| `coder-trust-bundle` | Public default CAs, Homelab v1 and v2 | Coder and Coder workspaces |

The [Infisical ACME issuer](../infrastructure/cert-manager/infisical-acme/05-cluster-issuer.yaml)
has its own inline `spec.acme.caBundle`. When the root changes, regenerate
that value from the same v2 PEM.

```sh
base64 < pki/public/homelab-root-v2.crt | tr -d '\n'
```

The base64 value authenticates the ACME directory's HTTPS certificate.
The separate [Ansible OIDC template](../ansible/playbooks/certificates/templates/authentication.yaml.j2)
embeds the PEM for the K3s API server's connection to Keycloak.

## Single-window cutover

1. Confirm the new Caddy configs and local enrollment files are staged, including
   Fusion's file-backed `infisical.lab` certificate. Keep the previous proxy
   configs and an administrative K3s kubeconfig available for rollback.
2. Start Fusion on v2, verify the Infisical API and ACME directory with the public
   v2 PEM, then start Rpivn and Tantrum on v2. Keep the database and Infisical
   backend available when bringing Fusion Caddy up.
3. Sync the cert-manager application to publish the trust sources. Wait for the
   new bundles, then sync ESO and the consuming applications. Confirm that
   the Infisical store is ready and an ExternalSecret refresh succeeds before
   relying on the GitOps-managed ACME issuer.
4. Run the Ansible certificate playbook for the affected hosts. Confirm each K3s
   server's active OIDC configuration uses the v2 root and verify a fresh login.
   Recreate containers with single-file CA bind mounts and roll workloads that
   cache trust at startup.
5. Verify a fresh Infisical ACME order, Keycloak login, and fresh logs, metrics,
   and traces arriving at Tantrum. Retire the old trust-manager Bundles and
   ConfigMaps through GitOps after the replacement workloads are healthy.

The old proxy roots are available in the previous Git revision for rollback.
Restore the previous serving and trust configurations together if you revert
the cutover.
