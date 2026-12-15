# Fluent Bit pod logs

**Kubernetes pod agents only.** Host agents keep their separate Ansible playbook.

```mermaid
flowchart LR
  F[Fluent Bit in K3s] -->|HTTPS: app token| C[Tantrum Caddy]
  C -->|/v1/logs| G[Tantrum OTel gateway]
  G --> L[Tantrum Loki]
  UI[Tantrum Grafana] -->|queries| L
```

## Settings and profile selection

Each file under `profiles/` is a **complete, directly editable configuration**, no inherited overrides.

| Per node | survival | light | buffered | busy |
|---|---:|---:|---:|---:|
| Records/second | 20 | 100 | 100 | 200 |
| Log bytes/second | 32K | 128K | 128K | 256K |
| Waiting messages | RAM | RAM | Disk + RAM | Disk + RAM |
| Saved bookmarks | No | No | Yes | Yes |
| RAM input buffer | 1M | 2M | Chunk-based | Chunk-based |
| Disk queue cap | Unused | Unused | 64M | 64M |

Choose a node's profile in `manifest.yaml`, under `volumes → configMap → items`:

```yaml
- key: buffered.conf   # The profile to use
  path: whyachi.conf   # Kubernetes node name + .conf
```
Kubernetes supplies `NODE_NAME`; the collector opens `/fluent-bit/profiles/$(NODE_NAME).conf`. Unlisted nodes have no matching file and fail visibly.

`OnDelete` prevents configuration publication from restarting every collector.

Immutable, named ConfigMap snapshots keep existing pods on their current settings.

A recreated pod uses its node's latest published assignment. Change only the node you intend to trial.
