# Node Allocatable Protection & Pod Failover Mechanics

This document explains three Kubernetes mechanisms that govern worker stability, recovery, and capacity triage in this K3s homelab:

1. **Node resource protection (`kubelet`)** — how `Allocatable` memory/CPU reservations and eviction thresholds keep pods from freezing a worker VM.
2. **Node failure detection & pod failover** — how `kube-controller-manager`, `kube-apiserver` default tolerations, and Longhorn interact from the moment a node stops heartbeating until pods run on a surviving node.
3. **PriorityClass survival tiers & N-1 capacity budgeting** — how Kubernetes decides which workloads stay alive and which pause (`Pending`) when only one worker node survives.

---

## 1. Node Resource Protection (`kubelet` Allocatable & Eviction)

### Why it matters

Each worker VM (`huge`, `minotaur`) has **4 vCPU** and **4,912 MiB (`5029896Ki`) RAM**. By default in K3s, `Allocatable == Capacity`—nothing is reserved for the Linux kernel, `systemd`, `kubelet`, `containerd`, Cilium, or Longhorn. When pods collectively consume all host RAM, the kernel enters heavy reclaim/thrashing or freezes host daemons before `kubelet` can react, causing `kubelet` to stop posting heartbeats (`NodeStatusUnknown` / `NotReady`).

### Where it lives

- Worker node config: `/etc/rancher/k3s/config.yaml` under `kubelet-arg:` on `huge` and `minotaur`.

### How `Allocatable` is calculated

```text
Allocatable = Capacity - system-reserved - kube-reserved - eviction-hard
```

With the proposed reservations on a 4,912 MiB / 4 vCPU worker:

| Component | CPU | Memory | Role |
| --- | ---: | ---: | --- |
| `system-reserved` | `200m` | `256Mi` | Reserved for OS services (`systemd`, kernel, `sshd`, etc.). |
| `kube-reserved` | `200m` | `256Mi` | Reserved for Kubernetes node daemons (`kubelet`, `containerd`). |
| `eviction-hard` | — | `384Mi` | Hard floor subtracted from `Allocatable`; eviction starts when free host memory drops below this. |
| **Total reserved** | **`400m`** | **`896Mi`** | Kept out of pod scheduling. |
| **Remaining `Allocatable`** | **`3,600m`** | **`~4,016Mi`** | Available for pods (enforced at the cgroup level). |

### Configuration reference

```yaml
# Worker node: /etc/rancher/k3s/config.yaml
kubelet-arg:
  # 2x 256Mi reserved outside pod scheduling for OS daemons and k8s node services (kubelet/containerd).
  - "system-reserved=cpu=200m,memory=256Mi"
  - "kube-reserved=cpu=200m,memory=256Mi"
  # 384Mi also subtracted from Allocatable; when node available memory drops below this (or disk
  # thresholds trip), kubelet starts evicting pods immediately to protect the host.
  - "eviction-hard=memory.available<384Mi,nodefs.available<10%,imagefs.available<15%"
  # When memory eviction triggers, reclaim at least 128Mi before stopping so the node does not flap
  # right at the 384Mi boundary.
  - "eviction-minimum-reclaim=memory.available=128Mi"
  # Enforce the pod Allocatable boundary in Linux cgroups so pods collectively cannot consume
  # resources reserved for the host.
  - "enforce-node-allocatable=pods"
```

---

## 2. Node Failure Detection & Pod Failover

### End-to-end timeline

```text
Node stops posting kubelet heartbeats (e.g. VM crash, hang, or network partition)
        ↓
[1] node-monitor-grace-period (kube-controller-manager: default 40s, proposed 30s)
        ↓  grace period expires
Node marked Ready=Unknown (NotReady)
node.kubernetes.io/unreachable:NoExecute taint added to the node
        ↓
[2] Pod tolerationSeconds countdown begins (kube-apiserver default: 300s, proposed 120s)
        ├─ Node recovers before timer expires → taint removed, pods stay in place
        └─ Timer expires → Kubernetes evicts pods from the dead node
                ↓
[3] Rescheduling & Longhorn RWO detach/attach (~15–30s typical estimate)
        ├─ Deployments: replacement pod scheduled immediately; waits in ContainerCreating for volume
        └─ StatefulSets: waits for Longhorn to force-delete Terminating pod, then schedules & attaches
                ↓
Replacement pod starts on surviving worker
```

```text
Total failover = node-monitor-grace-period + tolerationSeconds + Longhorn detach/attach
Default:         40s                       + 300s (5 min)      + ~15–30s  ≈ 6 min
Proposed:        30s                       + 120s (2 min)      + ~15–30s  ≈ 2.5 min
```

*(Setting `tolerationSeconds` to `90` brings total wall-clock failover closer to ~2 minutes. Values below `60s` risk unnecessary eviction churn during a normal `k3s-agent` restart.)*

### Where the controls live

- **Control plane nodes** (`/etc/rancher/k3s/config.yaml` on `whyachi`, and on `tombstone` / `biteforce` when booted):
  - `kube-controller-manager-arg`: `node-monitor-grace-period`
  - `kube-apiserver-arg`: `default-not-ready-toleration-seconds` and `default-unreachable-toleration-seconds`
- **Storage layer** (`longhorn-system` Setting): `node-down-pod-deletion-policy` (already set to `delete-both-statefulset-and-deployment-pod`).

```yaml
# Control plane node: /etc/rancher/k3s/config.yaml
kube-apiserver-arg:
  # Default eviction wait injected into new pods for NotReady/Unreachable nodes (Kubernetes default: 300s).
  - "default-not-ready-toleration-seconds=120"
  - "default-unreachable-toleration-seconds=120"

kube-controller-manager-arg:
  # How long to wait after a node's last kubelet heartbeat before marking it Ready=Unknown (NotReady)
  # and applying the node.kubernetes.io/unreachable:NoExecute taint (Kubernetes default: 40s).
  - "node-monitor-grace-period=30s"
```

---

### Mechanism 1: `node-monitor-grace-period` (`kube-controller-manager`)

- **What it does:** Controls how long `kube-controller-manager` waits after a node's last `kubelet` heartbeat before marking the node `Ready=Unknown` (`NotReady`) and adding the `node.kubernetes.io/unreachable:NoExecute` taint.
- **How it behaves:** The pod's `tolerationSeconds` countdown does **not** begin until this grace period expires.
- **Guardrail:** Avoid setting this below `20s`—brief CPU or network blips can falsely taint healthy nodes.

---

### Mechanism 2: Node Taints & Default Pod Tolerations (`kube-apiserver`)

Every pod carries two tolerations by default:

| Key | Value | Operator | Effect | Default Seconds |
| --- | --- | --- | --- | ---: |
| `node.kubernetes.io/not-ready` | *(empty)* | `Exists` | `NoExecute` | `300` |
| `node.kubernetes.io/unreachable` | *(empty)* | `Exists` | `NoExecute` | `300` |

**What the node taints mean:**

| Taint on node | Meaning |
| --- | --- |
| `node.kubernetes.io/not-ready` | The node is reachable and actively reports `Ready=False`. |
| `node.kubernetes.io/unreachable` | The control plane lost contact with `kubelet` (`Ready=Unknown`). |

**How `NoExecute` works:**
- Unlike `NoSchedule` (which only blocks new pods), `NoExecute` **both** prevents new pods from being scheduled onto the tainted node **and** evicts pods already running there once their `tolerationSeconds` expires.
- If the node recovers and loses the taint before `tolerationSeconds` elapses, running pods remain untouched.

**Why every pod has these tolerations (and important caveats):**
- The `kube-apiserver` `DefaultTolerationSeconds` admission plugin automatically injects both tolerations into every pod **at pod creation time** unless the pod explicitly defines its own.
- **Detection vs. eviction:** `tolerationSeconds` is **not** how long Kubernetes waits to detect a dead node—it is how long Kubernetes waits for the node to recover before evicting pods.
- **Existing pods are unchanged:** Changing `default-*-toleration-seconds` only applies to newly created pods. Already-running pods keep their previous `tolerationSeconds` in their spec until recreated.
- **Per-pod overrides:** Specific critical workloads (such as `postgres-0`, `pi-dashboard`, or `kanboard`) can specify a shorter `tolerationSeconds` (for example `60`) directly in their pod spec to fail over faster than the cluster default.

---

### Mechanism 3: Longhorn RWO Volume Detach / Attach (`~15–30s`)

- **Estimate, not a fixed setting:** The `~15–30s` figure is the typical runtime for Longhorn to force-delete the stuck `Terminating` pod on the dead node (driven by `node-down-pod-deletion-policy=delete-both-statefulset-and-deployment-pod`), clear the stale `VolumeAttachment`, start the Longhorn engine on the surviving worker, and mount the volume.
- **What happens if it takes longer:** Nothing breaks—the replacement pod stays in `ContainerCreating` (retrying `AttachVolume`) until Longhorn finishes. If the failing node is severely lagging rather than fully offline, or under heavy I/O, this step can take 1–2+ minutes.
- **Does Longhorn have to detach before the pod reschedules?**
  - **Picking a new node (scheduling):** For **Deployments**, the replacement pod is scheduled onto a surviving node immediately. For **StatefulSets** (such as `postgres-0`), Kubernetes will not create the replacement pod until Longhorn force-deletes the old `Terminating` pod first (preserving at-most-one pod identity).
  - **Starting the container:** **Yes—always** for any `ReadWriteOnce` (RWO) volume. The replacement container cannot start until detach and re-attach succeed, ensuring two nodes can never mount and write to the same block device simultaneously and corrupt data.

---

## 3. PriorityClass Survival Tiers & N-1 Capacity Budgeting

### Why more tiers are better than fewer coarse tiers

Kubernetes **never preempts a pod of equal priority**—preemption only fires when a higher-priority pod needs `requests` that are currently held by lower-priority pods.

In the previous layout, almost every app sat in one crowded middle bucket (`homelab-dev = 50,000`): `postgres-0`, `coder`, `coder-workspace`, `pgadmin`, `kanboard`, `pi-dashboard`, `normal-ass-note`, and `agentgateway` (`~2,752 MiB` combined requests), while `prometheus-agent-0` and `fluent-bit` sat below all of them in `homelab-diagnostics = 20,000`. That caused three problems during a single-node outage:

1. **Equal-priority lottery:** Because `postgres-0` had the same priority as `pgadmin`, `kanboard`, and `coder-workspace`, Kubernetes could not evict a secondary app to make room for Postgres or a workspace—whichever pod happened to be on the surviving node first won by luck.
2. **Blind during an outage:** Because `prometheus-agent-0` and `fluent-bit` sat below every app in `homelab-dev`, secondary apps like `pgadmin` or `normal-ass-note` could push out live metrics and pod logs right when you needed Grafana to investigate why a node died.
3. **Coarse all-or-nothing degradation:** With only one middle tier, you cannot express graceful degradation (keep DB + observability first → keep Coder + workspace next → keep secondary dev apps only if RAM remains → pause GitOps/cert/secret controllers and media first).

Splitting that middle bucket into **purpose-built tiers** makes failover **deterministic**: Kubernetes always sheds the least-critical workloads first and automatically reschedules them as soon as the second worker returns `Ready`—with zero manual pause/resume scripts.

> **Prerequisite:** Scheduler preemption evaluates **`requests`**, not runtime memory usage or `limits`. Tight `requests` (e.g. `75%` of `limits` on `coder-workspace`) are what make PriorityClass preemption trigger cleanly *before* a worker runs out of physical RAM.

### Tier hierarchy (worker survival order)

*(Existing `homelab-foundation = 100,000` remains on control-plane `whyachi` for `kube-vip` and `tailscale`. `homelab-dev` keeps its existing `50,000` value because Kubernetes `PriorityClass.value` is immutable—placing `homelab-core = 85,000` and `homelab-coder = 70,000` above it avoids recreating existing classes. `kube-state-metrics` on `whyachi` moves to `homelab-core` at zero worker RAM cost.)*

| Tier | PriorityClass | Value | Workloads | Worker Mem Req (1 node) | Behavior when 1 worker dies |
| --- | --- | ---: | --- | ---: | --- |
| **0** | `system-*` + `longhorn-critical` | 1B–2B | Cilium (`agent` + `envoy`), CoreDNS, Longhorn (`manager`, `csi-*`, `global-manager`) | **~1,110 Mi** *(+`~300 Mi` unrequested `instance-manager`)* | Always stays up |
| **1** | `homelab-core` | **85,000** | `postgres-0` (`256Mi`), `prometheus-agent-0` (`576Mi`), `fluent-bit` (`64Mi`) | **896 Mi** | **Always stays up**—database + full live Grafana metrics & logs |
| **2** | `homelab-coder` | **70,000** | `coder` server (`448Mi`), `coder-workspace` (`768–1,536Mi`) | **1,216–1,984 Mi** | **Stays up on 1 node**—preempts Tiers 3–4; yields only to `homelab-core` |
| **3** | `homelab-dev` | **50,000** | `pgadmin` (`288Mi`), `normal-ass-note` (`112Mi`), `kanboard` (+1 proxy `120Mi`), `agentgateway` (`80Mi`), `hubble-*` (`144Mi`), `postgres-exporter` (`32Mi`) | **776 Mi** | Runs in leftover headroom; yields cleanly to `homelab-core` and `homelab-coder` |
| **4** | `homelab-optional` | **1,000** | `pi-dashboard` (`16Mi`), `stremio` (`256Mi`), `argocd-*` (`868Mi`), `cert-manager` + `trust-manager` (`288Mi`), `external-secrets` (`280Mi`), `*-oauth2-proxy`, `longhorn-ui` | **1,780 Mi** | **First to pause (`Pending`)** during a single-node outage; auto-resumes when the 2nd worker is `Ready` |

### Key placement rules

- **Why `coder` server and `coder-workspace` share `homelab-coder`:** Inside a workspace pod, `code-server` binds only to `127.0.0.1:13337`, and `coder agent` tunnels outbound to `coder.dev-coder.svc.cluster.local`. Without the `coder` server running, VS Code Browser (`*.coder.internal.quangsumi.dev`), Web Terminal, and new `coder ssh` / Zed sessions cannot connect (only emergency `kubectl exec` / `kubectl port-forward` still works). Keeping both in the same tier ensures a surviving workspace stays reachable.
- **Why `prometheus-agent-0` and `fluent-bit` sit in `homelab-core`:** Historical metrics/logs and host `node_exporter` / Proxmox scrapes already live off-cluster on **Tantrum (`VM 102`)**, so past data is always safe. Keeping `fluent-bit` (`64Mi`, `disk` profile) and `prometheus-agent-0` (`576Mi`, `remote_write` every 30s) in `homelab-core` ensures **live** pod logs, OOM/eviction events, and per-pod/Longhorn metrics keep streaming to Grafana while you investigate an active node outage.
- **Why `homelab-optional` is safe to pause:** When `argocd`, `cert-manager`, `trust-manager`, and `external-secrets` sit `Pending`, already-running workloads, existing Secrets, and existing TLS certificates keep working uninterrupted—only new GitOps syncs, secret rotations, and cert renewals wait until the second worker recovers.
- **Hidden RAM note (`instance-manager`):** Longhorn's `instance-manager` sets CPU requests (`480m`) but has `0 MiB` Kubernetes memory request while physically using `~298 MiB` P95 (`389 MiB` Max) per worker. Keeping `kubelet` host reservations active and sizing Tier 0–2 requests conservatively ensures real physical usage stays well below the `eviction-hard` threshold even during failover.

### N-1 survival math & workspace sizing (1.5 GiB vs 2 GiB)

With `kubelet` reservations active, one surviving worker has **`~4,016 MiB` allocatable RAM** (`~8,032 MiB` across both workers in normal operation, where all pods total `~7,266 MiB` requests with a 1.5 GiB workspace and `~13,002 MiB` total limits — cutting cluster overcommit from `285%` → `162%`):

```text
Tier 0 (system + Longhorn on 1 worker):  1,110 MiB  (plus ~300 MiB unrequested instance-manager)
Tier 1 (homelab-core):                  +  896 MiB  = 2,006 MiB  (2,010 MiB schedulable left)
```

Adding Tier 2 (`homelab-coder`: `448 MiB` server + workspace request at 75% of limit):

| Workspace size | `homelab-coder` req | Tier 0 + 1 + 2 total | Schedulable headroom on 1 worker | Practical verdict |
| --- | ---: | ---: | ---: | --- |
| **1 GiB** (`768Mi` req / `1,024Mi` lim) | `1,216 MiB` | `3,222 MiB` | **`794 MiB` spare** | Very comfortable; all of `homelab-dev` (`776Mi`) also fits. |
| **1.5 GiB** (`1,152Mi` req / `1,536Mi` lim) | `1,600 MiB` | `3,606 MiB` | **`410 MiB` spare** | **Daily-driver sweet spot for N-1 failover**—real P95 including `instance-manager` is `~3,369 MiB` vs `4,528 MiB` before `eviction-hard` (>1.1 GiB physical buffer). |
| **2 GiB** (`1,536Mi` req / `2,048Mi` lim) | `1,984 MiB` | `3,990 MiB` | **`26 MiB` spare** | **Fine in normal 2-node operation** (`382 MiB` cluster headroom; server and workspace spread via `podAntiAffinity`). Schedules on 1 surviving node, but leaves minimal burst margin—simultaneous spikes with `postgres-0` or `coder` can trigger `kubelet` eviction. |

