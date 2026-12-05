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

Use the playbooks in the first two rows as your normal entry points. The
remaining rows describe candidates for a separate cleanup after checking
operators' scripts and scheduled jobs.

| Keep or consolidate | Playbooks | Reason |
| --- | --- | --- |
| Keep for maintenance | `node-exporter`, `fluent-bit`, `certificates`, `ssh-keys` | Each manages a distinct service or access policy and can be run on a selected host. |
| Keep for onboarding and checks | `baseline`, `proxmox-agent`, `verify` | Baseline installs and starts the agent inside a guest. Proxmox-agent enables guest-agent access on the hypervisor. Verify reads effective state independently. |
| Consolidate into `verify` | `discover` | Both are read-only inspection. Keep discovery's OS and network-manager details as a detailed mode. Then retire the second entry point and update its guide links. |
| Retire the duplicate example | `ssh-keys/beginner` | Move its single-host walkthrough into the normal SSH key guide. The inventory-aware `ssh-keys` play can select Valkyrie and support password-authenticated bootstrap. |
| Archive after checking migration state | `fluent-bit-state-migration/main.yml` and `cleanup.yml` | They are for a specific old-to-new database and queue move on K3s nodes. Verify that live collectors use the new paths and that no cutover or rollback still needs the old state. Preserve the migration record in Git. |
| Review for retirement | `root-access` | This provisions direct root credentials. Remove it once the current recovery path and onboarding flow work through named SSH accounts with sudo or the Proxmox console. Keep it as a separately documented recovery tool if it still has a user. |
