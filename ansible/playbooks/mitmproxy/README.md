# mitmproxy Ansible Playbooks

Automates two workflows for the VLAN 44 `mitmproxy1` LXC (`CT 115`, `192.168.44.44`, `mitmproxy.lab`):

1. **`main.yml`** — Installs `mitmweb`, configures `sysctl` + `nftables` transparent NAT (`80`/`443` → `:8082`), restores the persistent CA cert/key, WireGuard server key, and Web UI password from **Infisical**, and starts `mitmweb.service`.
   Rebuilding the LXC from scratch does **not** require rotating the CA key or redistributing certificates to devices.
2. **`distribute-cert.yml`** — Installs or removes the **public** `mitmproxy-ca.crt` in Debian/Ubuntu OS trust (`/usr/local/share/ca-certificates/mitmproxy-ca.crt`) on chosen Linux hosts.

## Infisical Secrets (`project: homelab`, `env: shared`, path `/mitmproxy`)

| Path | Key | Purpose |
| :--- | :--- | :--- |
| `/mitmproxy` | `MITMPROXY_CA_CRT` | Public Root CA certificate PEM (matches `pki/public/mitmproxy-ca.crt`) |
| `/mitmproxy` | `MITMPROXY_CA_KEY` | Private Root CA key PEM (never committed to Git) |
| `/mitmproxy` | `WIREGUARD_CONF` | Persistent WireGuard server key JSON (`/etc/mitmproxy/wireguard.conf`) |
| `/mitmproxy` | `WEB_PASSWORD` | Password for `mitmweb` Web UI (`:8081`) |

## Usage

Run from `ansible/`:

```bash
# Syntax check both playbooks
ansible-playbook playbooks/mitmproxy/main.yml --syntax-check
ansible-playbook playbooks/mitmproxy/distribute-cert.yml --syntax-check

# Rebuild/reconcile mitmproxy1 LXC from Infisical
ansible-playbook playbooks/mitmproxy/main.yml --limit mitmproxy_hosts \
  -e @vault/mitmproxy-vault.yml --ask-vault-pass

# Reconcile service/nftables only (keep existing local keys on LXC)
ansible-playbook playbooks/mitmproxy/main.yml --limit mitmproxy_hosts \
  -e mitmproxy_infisical_enabled=false

# Distribute public CA cert to selected Linux VMs (from repo pki/public/mitmproxy-ca.crt)
ansible-playbook playbooks/mitmproxy/distribute-cert.yml --limit valkyrie --ask-become-pass

# Distribute directly from Infisical (/mitmproxy/MITMPROXY_CA_CRT)
ansible-playbook playbooks/mitmproxy/distribute-cert.yml --limit linux_vms \
  -e mitmproxy_ca_source=infisical -e @vault/mitmproxy-vault.yml --ask-vault-pass \
  -e @vault/vault.yml

# Remove/revoke trust from a VM
ansible-playbook playbooks/mitmproxy/distribute-cert.yml --limit valkyrie \
  -e mitmproxy_ca_state=absent --ask-become-pass
```

Full architecture, OPNsense Blip toggle rules, and client device setup live in [`docs/mitmproxy-vlan44.md`](../../../docs/mitmproxy-vlan44.md).
