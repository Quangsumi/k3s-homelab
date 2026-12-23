## Choose and apply

1. Edit `fluent_bit_profile` in settings.yml.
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

Switching profile rebuilds every managed setting; overrides from other profiles do not carry over.

```text
/var/lib/fluent-bit/host/
├── journal.db   ← bookmark: remembers where reading stopped
└── queue/      ← actual log messages waiting to be sent
```

1. **Switch to RAM:** these disk files stay where they are. The agent stops using them.
2. **Switch back to disk:** the playbook asks what to do with an unused bookmark. It changes nothing until you answer.

Example: the bookmark says **100**, but RAM mode already sent **101–200**:

| Your answer | What happens |
| --- | --- |
| **RESUME** | Read after 100 again. Logs 101–200 may appear twice in Grafana. |
| **NEW** | Delete the unused bookmark without backup. Start from the newest source entries. If 200 is still the latest, collection continues with 201. Unread older entries are skipped. |

> Keep `fluent_bit_position_action: ask` in the settings file. For one unattended run, deliberately add `-e fluent_bit_position_action=resume` or `-e fluent_bit_position_action=new_entries`.

## Profile settings

- **survival:** Least agent work; no queue/database writes. Can fall behind during noisy periods.
- **light:** More collection capacity, still RAM-only. Good when delivery is reliable and restart gaps are acceptable.
- **buffered:** Saves reading positions with a small disk queue. Candidate for healthy storage.
- **busy:** Higher CPU/collection budget for a noisy machine. Measure disk waits before keeping it.

| Setting key | `survival` | `light` | `buffered` | `busy` | Description |
| --- | --- | --- | --- | --- | --- |
| `cpu_quota_percent` | 5 | 5 | 5 | 10 | CPU cap as a percentage of **one core**. |
| `flush_seconds` | 10 | 10 | 10 | 10 | Seconds between flushing buffered logs to output. |
| `agent_diagnostic_log_level` | error | error | error | error | **Fluent Bit's own messages only**—does not filter host/app logs (all source severities are still collected; Grafana's `unknown` only means source severity wasn't identified). `error` avoids a rate-limit warning every second; override to `warn` or `info` temporarily when investigating the agent. |
| `rate_records` | 20 | 100 | 100 | 200 | Max log records **per input, per second** (applies to log data, not physical disk speed). |
| `rate_bytes` | 32K | 128K | 128K | 256K | Max log bytes **per input, per second** (applies to log data, not physical disk speed). |
| `memory_buffer` | 1M | 2M | 2M | 4M | Per-input buffer in RAM mode (not total agent memory). Disk-buffering mode uses `storage_max_chunks_up` instead. |
| `save_positions` | false | false | true | true | Saves read offsets to disk (`DB.Sync Normal`; `Full` not offered—fewer forced writes, larger recent-data loss window on sudden power loss). When `false`, logs that rotate while collection is paused can be missed. |
| `disk_buffering` | false | false | true | true | Buffers unsent logs on disk (`storage.sync normal` with checksums; `Full` not offered—fewer forced writes, larger recent-data loss window on sudden power loss). When `false` (RAM-only), unsent data is lost on restart. |
| `queue_limit` | 64M (unused) | 64M (unused) | 64M | 64M | Logical disk-queue cap; oldest chunks drop at the cap. Database and filesystem overhead is extra. |
| `storage_max_chunks_up` | 2 (unused) | 2 (unused) | 16 | 32 | Active chunks kept in RAM in disk-buffering mode (~2 MB max per chunk; prevents chunk-mmap deadlock on brief outages). |
| `storage_backlog_memory` | 1M (unused) | 1M (unused) | 8M | 16M | Limits how much older disk-queued backlog data is loaded back into RAM (must exceed 2 MB chunk ceiling). |
| `journal_max_entries` | 20 | 50 | 50 | 100 | Max journal entries fetched in one reading round. |
| `tail_batch_size` | 32K | 32K | 32K | 64K | Max bytes read in one existing/new file-read batch. |