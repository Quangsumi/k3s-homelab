# Host log agents

**One playbook, four complete profiles.** Choose `survival`, `light`, `buffered` or `busy` in
[settings.yml](settings.yml). Default is **buffered**. See [PROFILES.md](PROFILES.md) for every value and tradeoff.
Host agents collect VM/Proxmox journals. Kubernetes pod collectors keep their separate configuration.
K3s node VMs are included as machines: their OS/service journals are collected,
but this job does not read pod log files or change the pod DaemonSet.

## Apply a profile

Run from the repository's **`ansible/` folder on your Linux/WSL controller**:

```bash
ansible-playbook playbooks/fluent-bit/main.yml --limit valkyrie --check --diff \
  -e @vault/vault.yml -e @vault/logging-vault.yml --ask-vault-pass \
  -e '{"fluent_bit_verify_delivery":true}'
ansible-playbook playbooks/fluent-bit/main.yml --limit valkyrie \
  -e @vault/vault.yml -e @vault/logging-vault.yml --ask-vault-pass \
  -e '{"fluent_bit_verify_delivery":true}'
```

1. Choose the profile and any changes under **that profile's** overrides in `settings.yml`.
2. Select one host with `--limit`. The same command applies survival or any other profile.
3. Review the before/after measurements and Grafana. Choose another profile or host when ready.

No stages or automatic load thresholds. Several selected hosts are processed one at a time; failures stop the run.
Existing hosts skip package installation. For a new host, set `fluent_bit_install_package: true`.
Fluent Bit restarts only when configuration changes. No VM/K3s restart is performed.

- Preview: add `--check --diff`. Connection checks still run; new load/delivery cannot be proved in preview.
- Different Vault passwords: use `--vault-id hosts@prompt --vault-id logging@prompt` instead of `--ask-vault-pass`.
- For gateway outages, disable `fluent_bit_verify_delivery` explicitly; the run then makes no delivery claim.
- Before/after samples are optional: `fluent_bit_observe_load`. They report load without choosing a mode for you.

## Apply a gateway change to all host senders

Set the shared destination in [settings](settings.yml).
Keep the selected profile and overrides aligned with what you intend to deploy.
The same playbook reconciles the whole agent configuration, including the
profile. Use the preview flags above to review the existing settings first.

Run from the `ansible/` directory:

```bash
ansible-playbook playbooks/fluent-bit/main.yml --limit 'linux_vms:proxmox_hosts' \
  -e @vault/vault.yml -e @vault/logging-vault.yml --ask-vault-pass \
  -e '{"fluent_bit_verify_delivery":true}'
```

The playbook processes the selected hosts one at a time and checks Loki after
each host. Inventory overrides still apply. The [pod rollout](../../../apps/monitoring/fluent-bit/README.md#apply-a-gateway-change-to-all-pod-collectors)
uses the monitoring application in Argo CD.

## Connections and secrets

- Hosts need working SSH/sudo. Delivery checks SSH to Tantrum and use sudo Docker
  to query its Loki from the Grafana container. Include Tantrum's credentials in the host Vault as needed.
- Gateway: `otel.tantrum.lab:443` by default. The certificate and HTTP name are `otel.tantrum.lab`.
  `fluent_bit_gateway_logs_uri: /host/v1/logs` selects host ingestion; `/v1/logs` uses the separate app receiver.
- Settings live in [Fluent Bit settings](settings.yml).
  Both the agent and connection check read the same path variable.
- The logging Vault must contain `otel_gateway_host_bearer_token` set to the contents of
  Tantrum's `apps/otel-gateway/secrets/otel-host-otlp-bearer-token`, without `Bearer `.
  Do not reuse the old stack token or the new app/remote-write tokens.
- Public CA: [Homelab Root CA v2](../../../pki/public/homelab-root-v2.crt).
  This job copies it to `/etc/fluent-bit/gateway-ca.pem`.
- Tokens stay out of Git. Agent configuration and backups containing tokens are root-only; template diffs are hidden.
- Journald retention stays unchanged by default. Previously installed retention settings are not removed.

| Setting | Meaning |
| --- | --- |
| `fluent_bit_monitoring_host: tantrum` | Inventory machine where Docker/Loki delivery checks run |
| `fluent_bit_monitoring_ssh_user: tantrum` | SSH login for that machine |
| `fluent_bit_monitoring_directory` | Monitoring Compose project folder on that machine |
| `otel_gateway_host_bearer_token` | Gateway-owned host ingestion credential used by Fluent Bit |

Before running, edit your encrypted logging vars:

```bash
ansible-vault edit vault/logging-vault.yml
```

Rename the old `fluent_bit_external_token` key to `otel_gateway_host_bearer_token`
and give it the new gateway's host token value. The old key is no longer read.
This renames the Ansible setting; it does not change the gateway's secret filename or rotate its token.

This update prepares a destination change; no host agents have been changed by preparing it.
Existing installations keep `fluent_bit_install_package: false`. Keep your selected
profile to avoid changing buffering at the same time. A changed config/CA restarts
Fluent Bit when you run this job. Logs waiting in a reused disk queue may go to
the new destination; unsent RAM-buffered logs may be lost during the restart.

Delivery verification defaults to enabled. The checks query Loki in Tantrum’s Docker stack.
Grafana and Loki must already be running there. For the Proxmox hosts, use
`--limit endgame,deepsix`. To select every inventoried VM and Proxmox host, use
`--limit 'linux_vms:proxmox_hosts'`; inspect that list with `--list-hosts` first.

## Onboard Fusion

Fusion is in `shared_services` at `192.168.70.164`. This run targets only
Fusion and requires the host-ingestion credential in the logging Vault.

```bash
ansible-playbook playbooks/node-exporter/main.yml --limit fusion
ansible-playbook playbooks/fluent-bit/main.yml --limit fusion \
  -e @vault/logging-vault.yml --ask-vault-pass -e fluent_bit_install_package=true
```

The exporter must pass a probe from Tantrum. The log play writes a unique
journal marker and waits for it in Loki. Add Fusion to Tantrum's scrape
inventory to collect Node Exporter and Fluent Bit self-metrics.

## Profile changes and saved state

Every profile is complete. The collection is rebuilt from the selected profile and its own overrides, never the previous profile.
All profiles use `/var/lib/fluent-bit/host/`: `journal.db` remembers where reading stopped; `queue/` holds unsent logs.
Returning from RAM asks **RESUME** (use the old bookmark; duplicates possible) or **NEW** (delete the unused bookmark without backup; read new entries).
Both keep the queue. Its waiting messages are still sent. No extra state folder is created.
[Line-number example and unattended choices](PROFILES.md#existing-state-no-silent-replay-or-deletion).
RAM modes can lose unsent logs on restart. Positions alone do not preserve unsent RAM logs.
`agent_diagnostic_log_level` affects Fluent Bit's own messages only; all host/application severities are collected.

## View logs

Grafana → **Dashboards → Logs**:

- **Host Logs:** choose a machine and system service.
- **Pod Logs:** choose a namespace, application and pod.
- **Log Delivery:** heartbeat age under five minutes indicates current host delivery; a backlog can make it red.

[New gateway paths](https://github.com/Quangsumi/tantrum-monitoring/blob/main/apps/otel-gateway/README.md).
Pod-state [migration and cleanup](../../archive/fluent-bit-state-migration/README.md) are archived one-time jobs.

Settings in settings.yml are loaded through vars_files and override inventory values. Use -e for temporary run overrides; keep credentials in Vault.
