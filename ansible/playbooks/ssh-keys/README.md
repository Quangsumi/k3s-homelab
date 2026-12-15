```bash
cd ansible
ssh-keygen -lf playbooks/ssh-keys/keys/winterfell.pub
ansible-playbook playbooks/ssh-keys/main.yml --syntax-check
ansible-playbook playbooks/ssh-keys/main.yml --list-hosts
ansible-playbook playbooks/ssh-keys/main.yml --private-key ~/.ssh/homelab_laptop --check --diff
ansible-playbook playbooks/ssh-keys/main.yml --private-key ~/.ssh/homelab_laptop
ssh -o BatchMode=yes -o IdentitiesOnly=yes -i ~/.ssh/homelab_laptop root@endgame.host.lab true
```
