# SSH access

Run from `ansible/` on a controller that already has access. The play adds the
three public identities in [group vars](../../inventory/group_vars/all/main.yml)
to each inventory login, preserves unrelated keys and processes one host at a time.
Both Proxmox root accounts link to the same cluster file at
`/etc/pve/priv/authorized_keys`. A change through either node affects both.

| Public key | Origin | SHA256 fingerprint |
| --- | --- | --- |
| winterfell.pub | Laptop, also authorized on Pi, Valkyrie, Tantrum and Proxmox | `ltplUQ5xYpYLDqIs4OhqqlNmI2aoaUOpk8bvO6kcgdg` |
| valkyrie.pub | valkyrie@valkyrie, ~/.ssh/id_ed25519.pub | `PjnfoHAp9uBGK3fW4b33Ku82yYPly5wguqePAehlDy4` |
| rpivn.pub | pi@rpivn, ~/.ssh/id_ed25519.pub | `2S0W35WA5UZYDGL4MHeTzAWTUIDwcafMSzfAVDH4g4A` |

The previous local `keys/laptop.pub` stays ignored. Compare it with
`ssh-keygen -lf playbooks/ssh-keys/keys/winterfell.pub` before rollout.
Keep each private key on its original machine. Agents need access to that
account's identity or SSH agent and network access to the target.

`linux_vms:proxmox_hosts` currently covers Whyachi, Huge, Minotaur, Valkyrie,
Tantrum, Fusion, Hydra and both Proxmox nodes. Hydra and Proxmox use root.
The other logins match the inventory names. Pi is a source only. Stopped
Tombstone, Biteforce and Beta, the template, the router container and the
OPNsense appliance Blip are outside these groups. Manage Blip's authorized
keys through OPNsense.

## Preview and apply after review

Tantrum requires an existing key. The inventory defaults to the laptop's
`~/.ssh/homelab_laptop`. Select the controller identity explicitly for all hosts
when running from another machine.

```bash
ansible-playbook playbooks/ssh-keys/main.yml --list-hosts
ansible-playbook playbooks/ssh-keys/main.yml -e "ansible_ssh_private_key_file=$HOME/.ssh/homelab_laptop" --check --diff
# After approval, repeat without --check --diff.

# For hosts requiring initial password access, use the existing encrypted vault.
ansible-playbook playbooks/ssh-keys/main.yml -e @vault/vault.yml --ask-vault-pass -e bootstrap_password_auth=true --check

# After rollout, test from each source with the corresponding private key.
ssh -o BatchMode=yes -o IdentitiesOnly=yes -i ~/.ssh/id_ed25519 root@endgame.host.lab true
```
