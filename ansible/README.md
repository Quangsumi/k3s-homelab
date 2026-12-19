# One time installation
```bash
sudo apt update
sudo apt install -y python3 python3-venv openssh-client sshpass openssl

cd '/mnt/d/OneDrive/Desktop/Side Quests/PETs/k3s-homelab/ansible'

# `venv` keeps Ansible's Python packages separate from Ubuntu's own packages.
# 
python3 -m venv ~/.venvs/homelab-ansible
source ~/.venvs/homelab-ansible/bin/activate

python -m pip install -r requirements.txt
ansible-galaxy collection install -r requirements.yml

export ANSIBLE_CONFIG="$PWD/ansible.cfg"

ansible --version
```

# Each new terminal

```bash
source ~/.venvs/homelab-ansible/bin/activate
cd '/mnt/d/OneDrive/Desktop/Side Quests/PETs/k3s-homelab/ansible'
export ANSIBLE_CONFIG="$PWD/ansible.cfg"
```

# Trust the VM's identity

```bash
# Check the VM's fingerprint before allow SSH to trust it.
# ssh_host_ed25519_key.pub is VM’s public SSH key
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub

# Auto trust a host that never seen before,
# but reject a host whose saved identity has changed
export ANSIBLE_SSH_COMMON_ARGS='-o StrictHostKeyChecking=accept-new'

# Remove the override with:
# unset ANSIBLE_SSH_COMMON_ARGS
# 
# Do not disable host-key checking globally.
```

# Store credentials in Vault

```bash
# Create the file if absent:
EDITOR=nano ansible-vault create vault/vault.yml

# Edit an encrypted file:
EDITOR=nano ansible-vault edit vault/vault.yml

# Encrypt an existing plain YAML file, then edit it:
ansible-vault encrypt vault/vault.yml
```

# Common command pattern

| Add this | To do this |
|---|---|
| `--limit valkyrie,huge` | Select several VMs |
| `--limit workers` | Select an inventory group |
| No `--limit` | Select every host allowed by that playbook |
| `-e @vault/vault.yml --ask-vault-pass` | Load saved credentials |
| `--ask-become-pass` | Type one shared sudo password instead |
| `-e ansible_user=root` | Use root for this run, after root access is ready |
| `--syntax-check` | Check Ansible syntax without running tasks |


# Roles, modules, collections and Galaxy

| Term | What it contains | Example |
| --- | --- | --- |
| Module | One kind of action used by a task | `ansible.builtin.apt` installs a package |
| Role | Related tasks + inputs + supporting files | `node_exporter/` |
| Collection | A versioned bundle of roles, modules and/or plugins | `ansible.posix` |
| Ansible Galaxy | A place to find/share roles and collections | Download with `ansible-galaxy` |

```bash
# requirements.yml already download a community 
# collection `ansible.posix` for ssh-key job
# 
ansible-galaxy collection install -r requirements.yml
```

```bash
# Download a standalone community role
# 
ansible-galaxy role install geerlingguy.apache --roles-path ./vendor_roles
```
