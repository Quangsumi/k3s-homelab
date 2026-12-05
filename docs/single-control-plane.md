# Reduce K3s to one control-plane VM

The current servers are Tombstone (VM 100), Whyachi (VM 101), and Biteforce
(VM 111). They vote in embedded etcd. Two of three votes are required for
quorum. A single voting server trades control-plane failover for lower memory
and disk use. Proxmox quorum and the Pi QDevice are separate.

Choose the survivor after testing its datastore latency, direct console
access and host headroom. Whyachi on Deep Six is a candidate because this
would free one 2 GiB server on each hypervisor, and Whyachi already has a
replication job. Confirm that Deep Six can sustain the workload alongside
Blip and Huge. Replication preserves a recovery copy and the sole K3s VM
still needs a functioning host and disk.

## Prepare

1. Choose a maintenance window. Confirm the API and all three etcd endpoints
   are healthy. Save a fresh K3s etcd snapshot and the associated server token
   securely off both Proxmox hosts. Verify the snapshot and separately verify
   Longhorn and application backups.
2. Keep the existing API name `kube-vip.lab` and address `192.168.30.69`.
   Verify the survivor can advertise the VIP on VLAN 30 and present a
   certificate valid for the API names used by clients. Confirm worker join
   URLs and administrative kubeconfigs use the stable API endpoint. Keep LAN
   ingress at `192.168.30.210`.
3. Inspect apps assigned to each retiring server, including CoreDNS, Traefik,
   Tailscale proxies and controller workloads. Check affinities, tolerations,
   disruption budgets and local storage. Cordon and drain the retiring nodes
   while the API has quorum. Check rescheduling and preserve local data
   before approving any eviction that would discard it.

## Change membership

1. Stop K3s on the two retiring servers. Put their Proxmox HA resources in
   the stopped state and account for VM autostart. Keep both VM disks and
   configurations available for future reuse.
2. Stop K3s on the survivor and run a one-time `k3s server --cluster-reset`
   with its existing server configuration. This resets membership using its
   local datastore. Then start its normal K3s service. Follow the K3s restore
   procedure with `--cluster-reset-restore-path` and the original token if
   recovering from the verified snapshot instead.
3. Verify the survivor is the only etcd member. Check API readiness directly
   and through the VIP, both workers, CoreDNS, Longhorn, ingress and secret
   sync. Remove stale Kubernetes Node objects after confirming the retired
   VMs are off. Put the two powered-off hosts in an inactive inventory group
   outside the default playbook targets and record the survivor in
   `control_planes`. Align monitoring targets once the cutover is complete.

## Rejoin a parked VM

Boot the VM with K3s held stopped. Securely move its old etcd database aside,
then configure its server join settings for the current API endpoint and token.
Join one server at a time and verify membership, readiness and scheduling after
each join. Keep the saved disks for rollback and diagnostics. Membership and
data on those disks belong to the previous cluster topology.

See [K3s etcd snapshot and cluster reset](https://docs.k3s.io/cli/etcd-snapshot)
and [etcd membership reconfiguration](https://etcd.io/docs/v3.6/op-guide/runtime-configuration/).
