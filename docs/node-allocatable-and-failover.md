# Node Allocatable Protection & Pod Failover Mechanics

This document explains two Kubernetes mechanisms that govern worker stability and recovery in this K3s homelab:

1. **Node resource protection (`kubelet`)** — how `Allocatable` memory/CPU reservations and eviction thresholds keep pods from freezing a worker VM.
2. **Node failure detection & pod failover** — how `kube-controller-manager`, `kube-apiserver` default tolerations, and Longhorn interact from the moment a node stops heartbeating until pods run on a surviving node.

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
