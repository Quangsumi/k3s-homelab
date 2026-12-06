# Archived Ansible procedures

- [Fluent Bit pod state migration](fluent-bit-state-migration/README.md) records the one-time move to `/var/lib/fluent-bit/pods` and the old-state cleanup procedure. The cluster already mounts the new path.
- [Root access bootstrap](root-access/README.md) remains available for console-led recovery. Use the active SSH key playbook for normal account access.

These playbooks are outside the routine catalog. Review the current inventory,
operator access and state before running them.
