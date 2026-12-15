```bash
cd ansible
ansible-playbook playbooks/certificates/main.yml --syntax-check
ansible-playbook playbooks/certificates/main.yml --limit pki_consumers --list-hosts
ansible-playbook playbooks/certificates/main.yml --limit pki_consumers -e @vault/vault.yml --ask-vault-pass --check --diff
ansible-playbook playbooks/certificates/main.yml --limit pki_consumers -e @vault/vault.yml --ask-vault-pass
```
