## Security model

Each application connects with its own database role and controls only its own database:

| Role | Access |
| --- | --- |
| `litellm_user` | Owns and manages only the `litellm` database |
| `normal_ass_note_user` | Owns and manages only the `normal-ass-note` database |
| `link_sort_user` | Owns and manages only the `link_sort` database |
| `coder_user` | Owns and manages only the `coder` database |
| `postgres_exporter` | Reads monitoring statistics via `pg_monitor` |
| `quangsumi` | Superuser for administration only |

Revoke `PUBLIC` connect on each database and grant explicitly:

```sql
REVOKE CONNECT ON DATABASE litellm FROM PUBLIC;
GRANT CONNECT ON DATABASE litellm TO litellm_user;
```
