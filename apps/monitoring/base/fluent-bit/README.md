# Fluent Bit pod logs

**Kubernetes pod agents only.** Host agents keep their separate Ansible playbook.

```mermaid
flowchart LR
  F[Fluent Bit in K3s] -->|HTTPS: app token| C[Tantrum Caddy]
  C -->|/v1/logs| G[Tantrum OTel gateway]
  G --> L[Tantrum Loki]
  UI[Tantrum Grafana] -->|queries| L
```

## Two-profile model (`disk` default vs `ram`)

Each file under `profiles/` is a **complete, directly editable configuration** using Fluent Bit vendor defaults.

| Per node | `disk` (default) | `ram` |
|---|---|---|
| Storage mode | `filesystem` (`/var/lib/fluent-bit/pods/queue`) | `memory` (no disk queue) |
| Saved bookmarks | Yes (`flb_kube.db`) | No |
| Chunks / Buffer | `max_chunks_up 128`, `backlog.mem_limit 5M`, `total_limit_size 64M` | `Mem_Buf_Limit 5M` |
| Retry limit | `5` | `5` |
| Rate gate | `100` records/s · `128K`/s | `100` records/s · `128K`/s |

Choose a node's profile in `manifest.yaml`, under `volumes → configMap → items`:

```yaml
- key: disk.conf      # disk.conf (default) or ram.conf
  path: whyachi.conf  # Kubernetes node name + .conf
```

Kubernetes supplies `NODE_NAME`; the collector opens `/fluent-bit/profiles/$(NODE_NAME).conf`. Unlisted nodes have no matching file and fail visibly.

`OnDelete` prevents configuration publication from restarting every collector. Immutable, named ConfigMap snapshots keep existing pods on their current settings until recreated.
