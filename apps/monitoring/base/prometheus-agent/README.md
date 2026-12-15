# Prometheus Agent — Kubernetes metrics to Tantrum

```mermaid
flowchart LR
  K[Kubernetes API: discovery and node metrics] -->|samples| A[Prometheus Agent]
  P[Cluster apps and exporters] -->|samples| A
  E[Etcd members: HTTP 2381] -->|samples| A
  A --> W[Own 5 GiB disk buffer]
  W -->|HTTPS + bearer token| C[Tantrum Caddy]
  C --> T[Tantrum Prometheus]
  G[Grafana] -->|queries| T
```

### Need to enable etcd metrics
> search procedure to enable and expose etcd metrics endpoints on k3s


### Inspect Agent's scrape targets

```bash
# On your Kubernetes controller:
# 
kubectl -n monitoring port-forward statefulset/prometheus-agent 9095:9095
```

Open `http://localhost:9095/targets`. This will show targets from the Agent (API/scheduler/controller/etcd/kubelet/cAdvisor).

**Tantrum's `/targets` page will not list these remote scrapes.**

The queries below show forwarded `up` samples in central Prometheus.

The second query should be empty once all jobs are reachable.

```promql
count by (job) (up{cluster="k3s-homelab"} == 1)
up{cluster="k3s-homelab"} == 0
```

| Job | UP count |
| --- | --- |
| `kubernetes-apiserver` | 3 |
| `kubernetes-scheduler` | 3 |
| `kubernetes-controller-manager` | 3 |
| `kubernetes-etcd` | 3 |
| `kubernetes-kubelet` | 5 |
| `kubernetes-cadvisor` | 5 |
| `kube-state-metrics`, `kube-state-metrics-self`, `prometheus-agent` | 1 each |
| `node-exporter` with the cluster label | 5; direct scraping |

# Explain Components purpose

| Component | Purpose in this stack |
|---|---|
| kube-state-metrics | Generates metrics describing Kubernetes objects |
| cAdvisor | Generates container resource metrics |
| kubelet `/metrics` | Generates kubelet operational metrics |

### Kubelet

Node agent run on every node, responsible for:

- starting and stopping pods
- communicating with containerd
- mounting pod volumes
- running health probes
- reporting node and pod status
- exposing operational metrics

```text
# Prometheus reaches kubelet's metrics at valkyrie node

/api/v1/nodes/valkyrie/proxy/metrics
```

### cAdvisor

Container metrics: cpu, mem, network, filesystem, throttling

Kubernetes embeds cAdvisor functionality in the kubelet, so there is no separate cAdvisor Deployment.

```text
# Prometheus get container's metrics on Valkyrie node:

/api/v1/nodes/valkyrie/proxy/metrics/cadvisor
```
