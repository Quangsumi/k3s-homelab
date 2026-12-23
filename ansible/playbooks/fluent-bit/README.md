## Choose and apply

1. Edit `fluent_bit_profile` (`disk` or `ram`) in `settings.yml`.
2. Optionally edit **only that profile's** entry under `fluent_bit_profile_overrides`.
3. Run from the repository's **`ansible/` folder on Linux/WSL**:

```bash
# Different Vault passwords, use
# --vault-id hosts@prompt --vault-id logging@prompt
# instead of --ask-vault-pass.
#
ansible-playbook playbooks/fluent-bit/main.yml --limit valkyrie --check --diff \
  -e @vault/vault.yml -e @vault/logging-vault.yml --ask-vault-pass \
  -e '{"fluent_bit_verify_delivery":true}'

ansible-playbook playbooks/fluent-bit/main.yml --limit valkyrie \
  -e @vault/vault.yml -e @vault/logging-vault.yml --ask-vault-pass \
  -e '{"fluent_bit_verify_delivery":true}'
```

## Switching profile

Switching profile rebuilds every managed setting; overrides from the other profile do not carry over.

```text
/var/lib/fluent-bit/host/
├── journal.db   ← bookmark: remembers where reading stopped
└── queue/       ← actual log messages waiting to be sent
```

1. **Switch to `ram`:** these disk files stay where they are. The agent stops using them.
2. **Switch back to `disk`:** the playbook asks what to do with an unused bookmark. It changes nothing until you answer.

Example: the bookmark says **100**, but `ram` mode already sent **101–200**:

| Your answer | What happens |
| --- | --- |
| **RESUME** | Read after 100 again. Logs 101–200 may appear twice in Grafana. |
| **NEW** | Delete the unused bookmark without backup. Start from the newest source entries. If 200 is still the latest, collection continues with 201. Unread older entries are skipped. |

> Keep `fluent_bit_position_action: ask` in the settings file. For one unattended run, deliberately add `-e fluent_bit_position_action=resume` or `-e fluent_bit_position_action=new_entries`.

## Two-profile model (`disk` vs `ram`)

- **`disk` (default):** Vendor-recommended filesystem buffer (`storage.type filesystem`) with saved journal bookmarks, upstream chunk/backlog defaults (`storage.max_chunks_up 128`, `storage.backlog.mem_limit 5M`), a `64M` queue cap, and `Retry_Limit 5`. Logs survive a short Tantrum outage without drops.
- **`ram`:** Memory-only (`storage.type memory`, `Mem_Buf_Limit 5M`, `Retry_Limit 5`), no disk queue or bookmark DB. Impossible to hit `.flb`/mmap issues; `journalctl` still keeps local history.

| Setting key | `disk` (default) | `ram` | Description |
| --- | --- | --- | --- |
| `disk_buffering` | `true` | `false` | `storage.type filesystem` (`storage.sync normal`, checksums on) vs `storage.type memory`. |
| `save_positions` | `true` | `false` | Saves journal read offsets to `journal.db` (`DB.Sync Normal`). |
| `storage_max_chunks_up` | `128` | `128` (unused) | Upstream Fluent Bit default for active chunks in RAM during disk buffering. |
| `storage_backlog_memory` | `5M` | `5M` (unused) | Upstream Fluent Bit default for backlog RAM when draining disk-queued chunks. |
| `queue_limit` | `64M` | `64M` (unused) | Logical disk-queue cap (`storage.total_limit_size`); oldest chunks drop at the cap. |
| `memory_buffer` | `5M` (unused) | `5M` | `Mem_Buf_Limit` in `ram` mode. |
| `cpu_quota_percent` | `5` | `5` | Systemd `CPUQuota` percentage of one core. |
| `flush_seconds` | `10` | `10` | Seconds between flushing buffered logs to output. |
| `rate_records` / `rate_bytes` | `100` / `128K` | `100` / `128K` | `Rate_Gate` ceiling per input per second. |
| `Retry_Limit` (template) | `5` | `5` | Prevents stuck/stale chunks from blocking the pipeline forever. |
