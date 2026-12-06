## Common command pattern

| Add this | To do this |
|---|---|
| `--limit valkyrie` | Select one VM |
| `--limit valkyrie,huge` | Select several VMs |
| `--limit workers` | Select an inventory group |
| No `--limit` | Select every host allowed by that playbook |
| `-e @secrets/vault.yml --ask-vault-pass` | Load saved credentials |
| `--ask-become-pass` | Type one shared sudo password instead |
| `-e ansible_user=root` | Use root for this run, after root access is ready |
| `--syntax-check` | Check Ansible syntax without running tasks |

## Playbook catalog

| Purpose | Start here |
| --- | --- |
| Host metrics and logs | `node-exporter` and `fluent-bit` |
| Certificate trust and SSH keys | `certificates` and `ssh-keys` |
| Guest setup | `baseline` for packages and the in-guest agent, plus `proxmox-agent` for the VM-side option |
| Guest verification and discovery | `verify`, with `-e verify_details=true` for OS and network-manager details |

The SSH key guide covers a single-host bootstrap. Use `--limit valkyrie` with the
same inventory-aware playbook. [SSH keys](playbooks/ssh-keys/README.md)

[Archived playbooks](archive/README.md) retain the old Fluent Bit state migration
and direct root provisioning procedures for incident recovery.
