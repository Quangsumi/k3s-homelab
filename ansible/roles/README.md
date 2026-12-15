## 1. Where each part lives

```text
ansible/
├── ansible.cfg                         # Where Ansible finds inventory and roles
├── requirements.yml                    # Downloaded collection dependencies
├── inventory/
├── playbooks/node-exporter/
│   ├── main.yml                         # Playbook that calls the role
├── roles/node_exporter/                 
│   ├── defaults/main.yml                # Default values if Playbook not specify
│   ├── tasks/main.yml                   # Role entry point
│   ├── tasks/install.yml                
│   ├── handlers/main.yml                
│   ├── templates/listen.conf.j2           
└── vendor_roles/                        # Downloaded roles; ignored by Git
```

```
# This lets nested playbooks find the shared roles. 

[defaults]
roles_path = ./roles:./vendor_roles
```

## Defaults versus Override in playbook

```yaml
# roles/node_exporter/defaults/main.yml
# Default values, does not need to know what caller's inputs are
node_exporter_listen_address: ''  # Required input; caller chooses an address
node_exporter_port: 9100
node_exporter_verify_from: ''     # No extra monitoring-machine probe by default
```

```yaml
# playbooks/node-exporter/main.yml
# Playbook inputs specifically override those role defaults above
node_exporter_listen_address: "{{ network_address | default(ansible_host | default('')) }}"
node_exporter_verify_from: tantrum
```

## Example reusing Roles

```yaml
# eg: create a reusable playbook 
# playbooks/observability-stack/main.yml
#
- name: Maintain host metrics and logs
  hosts: linux_vms:proxmox_hosts
  become: true
  gather_facts: false
  serial: 1
  any_errors_fatal: true
  vars_files:
    - ../fluent-bit/settings.yml
  vars:
    node_exporter_listen_address: "{{ network_address }}"
    node_exporter_verify_from: tantrum
  roles:
    - node_exporter
    - fluent_bit
```
