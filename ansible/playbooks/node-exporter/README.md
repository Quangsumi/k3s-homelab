```bash
# Use existing SSH/Vault setup 
# -e @vault/vault.yml --ask-vault-pass
# or --ask-become-pass as appropriate. 

ansible-playbook playbooks/node-exporter/main.yml --syntax-check
ansible-playbook playbooks/node-exporter/main.yml --list-hosts
ansible-playbook playbooks/node-exporter/main.yml --limit valkyrie --check --diff
ansible-playbook playbooks/node-exporter/main.yml --limit valkyrie
```
