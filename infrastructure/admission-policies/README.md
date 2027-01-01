# Homelab Admission Policies (`ValidatingAdmissionPolicy`)

Native Kubernetes CEL admission policies enforced inside `kube-apiserver` (zero extra pods or worker RAM).

## Included Policies

| Policy | Scope (Binding) | Rule | Initial Mode |
| --- | --- | --- | --- |
| `homelab-resource-guardrails` | `environment in [dev, homelab]` | Require `requests.memory` & `limits.memory`, `requests.memory >= 50%` of limit, `limits.memory <= 2Gi`, `limits.cpu <= 2`. | `Warn, Audit` |
| `homelab-workspace-memory-ratio` | `dev-coder-workspaces` | Require `requests.memory >= 75%` of `limits.memory`. | `Warn, Audit` |
| `homelab-require-priority-class` | `environment in [dev, homelab]` | Require explicit `homelab-*` `priorityClassName`. | `Warn, Audit` |
| `homelab-no-latest-image` | `environment in [dev, homelab]` | Ban `:latest` and untagged images (require explicit tag or `@sha256:` digest). | `Warn, Audit` |
| `homelab-protect-pvc-delete` | Cluster-wide (opt-in by PVC label) | Guard `DELETE` on PVCs labeled `homelab.quangsumi.dev/protect-delete=true`. | `Warn, Audit` |

System namespaces (`kube-system`, `longhorn-system`, `argocd`, `cert-manager`, `external-secrets`, `monitoring`, `postgres`) are excluded from pod guardrails via positive `environment in [dev, homelab]` namespace selection.

## Promoting from `Warn` to `Deny`

1. Sync `admission-policies` in ArgoCD and test with a dry-run pod:
   ```bash
   kubectl run vap-test -n dev-coder-workspaces --image=nginx:latest --dry-run=server
   ```
   You should see warning banners for missing resources, missing `priorityClassName`, and `:latest` image.
2. Fix any intentional or unintentional warnings in existing workloads (or adjust thresholds).
3. In `10-bindings.yaml`, change `validationActions: [Warn, Audit]` to `[Deny]` for the bindings you want enforced, and update `failurePolicy: Ignore` → `Fail` in the corresponding policy YAML.

## Opting a PVC into Delete Protection

```bash
kubectl label pvc -n postgres postgres-data-postgres-0 homelab.quangsumi.dev/protect-delete=true
```
To delete a protected PVC intentionally, remove the label first (`homelab.quangsumi.dev/protect-delete-`).
