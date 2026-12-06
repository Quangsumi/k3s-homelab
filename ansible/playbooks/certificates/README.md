# Distribute public certificate trust

This playbook reads the public roots in [`pki/`](../../../pki/README.md).
It publishes Homelab Root CA v2 for K3s OIDC, Proxmox host trust, monitoring
clients, and the Pi. The Pi uses Root CA v2 for Infisical and HTTPS dashboard
upstreams. Its native K3s CA verifies the Kubernetes API on port 6443.

## Preview and apply

Run from `ansible/` with your authorized inventory credentials.

```sh
ansible-playbook playbooks/certificates/main.yml --syntax-check
ansible-playbook playbooks/certificates/main.yml --limit pki_consumers --list-hosts
ansible-playbook playbooks/certificates/main.yml --limit pki_consumers --check --diff
ansible-playbook playbooks/certificates/main.yml --limit pki_consumers --diff
```

Use a host or group in `--limit` to restrict the run to reachable targets.
The playbook refreshes Proxmox system trust and restarts configured host
Fluent Bit agents when their CA file changes. Certificate distribution needs
no Fluent Bit bearer token.

## Verify consumers

- **K3s servers.** If `--authentication-config` points to
  `/etc/rancher/k3s/authentication.yaml`, verify its automatic reload and
  complete a fresh OIDC login. Servers still using `--oidc-ca-file` need
  their argument updated to `/etc/rancher/k3s/certs/homelab-root-v2.crt` and
  a K3s restart. See [K3s OIDC configuration](../../../rbac/README.md#oidc-configuration-on-k3s-servers).
- **Proxmox.** Test a fresh login against the Keycloak realm.
- **Tantrum.** Recreate consumers that bind-mount
  `shared/trust/outbound-ca-bundle.pem` as a single file, then verify Keycloak
  discovery. Check new host logs at the telemetry gateway after Fluent Bit restarts.
- **Valkyrie.** Verify the Arcane agent connects using Homelab Root CA v2
  from its existing `tantrum-caddy.pem` path.
- **Rpivn.** Verify the dashboard reaches Proxmox and the native Kubernetes API.
