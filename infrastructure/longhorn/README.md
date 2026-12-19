
### Required dependencies: iscsi-initiator-utils (Ubuntu/Debian)
```sh
sudo apt-get update
sudo apt-get install -y open-iscsi nfs-common
sudo systemctl enable iscsid
sudo systemctl start iscsid
sudo systemctl status iscsid
```
## StorageClass
- `longhorn` 
- `local-path`: default (unsless set `longhorn` as default)

```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: uptime-kuma-pvc
  namespace: uptime-kuma
spec:
  # Specify longhorn
  storageClassName: longhorn
  accessModes:
    - ReadWriteOnce
  resources:
    requests:
      storage: 200Mi
```

## Direct `hostPath`
`hostPath`: exposing a path from the host node inside the Pod.
```yaml
# Keep this Pod on the node whose folder contains the data.
# Must match the actual node label.
nodeSelector:
  kubernetes.io/hostname: huge
containers:
  - name: app
    image: your-app-image
    volumeMounts:
      - name: data
        mountPath: /data
# Put hostPath directly in the Pod’s volume configuration.
# No automatic protection against landing on another node
volumes:
  - name: data
    hostPath:
      path: /srv/demo-data
      type: Directory
# `type: Directory` requires the directory to exist on that node. 
# The application also needs filesystem permission to use it. 
```

# PV Allocation Mechanism

 Kubernetes schedules a Pod onto the node that holds its volume. It uses a restriction recorded on the PV, rather than relying on the PVC description.
```
Pod → PVC → local-path provisioner
              → creates directory on Huge
              → creates PV restricted to Huge
              → scheduler keeps consumers on Huge
```

```sh
# Show a selected node, but it's not the rule
kubectl -n <namespace> describe pvc <pvc-name>

# The PV is the place to inspect the restriction.
# look for Node Affinity, which identifies the allowed node or nodes.
kubectl describe pv <volume-name>
```
Scheduler reads the bound PV’s node affinity when choosing a node. If NO suitable node, the Pod stays Pending
