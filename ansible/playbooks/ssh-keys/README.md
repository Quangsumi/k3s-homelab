## First installation using saved VM passwords

```bash
ansible-playbook playbooks/ssh-keys/main.yml -e @vault/vault.yml --ask-vault-pass -e bootstrap_password_auth=true --check

ansible-playbook playbooks/ssh-keys/main.yml -e @vault/vault.yml --ask-vault-pass -e bootstrap_password_auth=true

# Later runs using the working SSH key, no vault needed
ansible-playbook playbooks/ssh-keys/main.yml

# Test key login without password fallback:
ssh -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no valkyrie@valkyrie.lab

# Use your existing Valkyrie login for the initial SSH connection.
ansible-playbook playbooks/ssh-keys/main.yml --limit valkyrie --ask-pass --check
ansible-playbook playbooks/ssh-keys/main.yml --limit valkyrie --ask-pass
```
