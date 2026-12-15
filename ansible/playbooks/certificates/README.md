# Public certificate distribution

Edit [pki_consumers.yml](../../inventory/group_vars/pki_consumers.yml) for
sources, destinations, consumers and owners. [hosts.yml](../../inventory/hosts.yml)
defines membership. The Fluent Bit role reads the same source and destination.
The play assumes existing application directories and requires an explicit limit.

From `ansible/`, preview the selection and changes using an existing SSH login.
Pass the encrypted vault with `-e @vault/vault.yml --ask-vault-pass` for sudo
when needed. Pi's application files are managed as pi without sudo.

```bash
ansible-playbook playbooks/certificates/main.yml --syntax-check
ansible-playbook playbooks/certificates/main.yml --limit pki_consumers --list-hosts
ansible-playbook playbooks/certificates/main.yml --limit fusion,valkyrie --check --diff
```

After review, select a host or group and remove `--check --diff` to apply.
A changed gateway CA restarts Fluent Bit where its configuration exists.
A changed Proxmox root triggers a system trust refresh. The play renders the
whole K3s authentication file, so review its issuer, audiences and claim mappings
before applying. For containers, recreate single-file bind mounts after atomic
replacement and reload processes that cache trust. In particular, recreate
Valkyrie's Arcane agent after changing its CA. The play leaves Compose services
running.

## Audit on 2026-12-16

Compared public certificate hashes, service configuration and mount sources
with the five application repositories. Tantrum was inspected via the Proxmox
guest agent on Deep Six. Pi's files and Compose configuration were readable,
but its Docker socket required additional access.

| Hosts | Observed trust and proposed action |
| --- | --- |
| Whyachi, Huge, Minotaur, Hydra, Tantrum, Endgame, Deep Six | Fluent Bit gateway CA matches Homelab Root v2. |
| Fusion, Valkyrie | Fluent Bit still uses the old Caddy Local Authority. Replace it with v2. The live otel.tantrum.lab chain verifies with v2. |
| Valkyrie | Arcane mounts the same old CA as a single file. Keep the filename and replace its contents with v2, verified against arcane.tantrum.lab. |
| Endgame, Deep Six | Both system trust files match v2. Both direct port 8006 endpoints serve chains trusted by v2. |
| Whyachi | The OIDC file and inline issuer CA match v2. The server CA matches the repository and verifies kube-vip.lab on 6443. Direct whyachi.lab returned a hostname mismatch. |
| Tantrum | Caddy ACME and the monitoring outbound file both match v2. Arcane's OIDC overlay references the outbound file. |
| Fusion | Caddy and Keycloak share v2. PostgreSQL and Redis each have a v2 client CA. |
| Pi | Caddy uses v2 for Proxmox and Blip, and the K3s server CA for the dashboard API. Kuma uses v2. |
| Pi, Fusion | Each Arcane bundle exactly matches its own system CA bundle followed by v2. |

## Material with a separate lifecycle

The following paths are recorded for rotation and troubleshooting. This play
does not issue certificates, copy private keys, prune old trust or overwrite
service-managed files.

| Host | Certificate and owner of rotation |
| --- | --- |
| Pi | Under `/home/pi/Desktop/rpivn-app/ca/`, Kuma uses `uptime-kuma-for-pg-fusion-fullchain.crt` and `uptime-kuma-for-pg-k3s-fullchain.crt` with matching private keys. Rotate these as client identities. The old `blip-webgui.pem` is self-signed and the active Caddy setting selects v2. |
| Fusion | Under `/home/fusion/fusion/`, rotate `postgres/lan-tls/server.crt`, `redis/lan-tls/server.crt` and `caddy/tls/infisical-bootstrap.fullchain.pem` with their respective service keys. |
| Proxmox | The node-specific `/etc/pve/local/pveproxy-ssl.pem` and cluster CA belong to Proxmox's certificate lifecycle. |
| Whyachi | K3s owns `/var/lib/rancher/k3s/server/tls/server-ca.crt`. Review the public repository copy on rotation. The older `/etc/rancher/k3s/certs/rpivn-caddy.crt` remains untouched. |
| Pi, Valkyrie | Legacy system anchors under `/usr/local/share/ca-certificates/` are `homelab-pi-caddy-root.crt` and `homelab-root-ca.crt` (v1), respectively. Review dependencies before removal. |
| Caddy hosts | Caddy manages ACME leaf certificates in its data storage. Kubernetes trust resources are maintained under the repository's `pki/` directory. |
