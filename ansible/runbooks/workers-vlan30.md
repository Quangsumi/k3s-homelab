# Huge and Minotaur in one VLAN 30 maintenance window

For a single outage covering every remaining VM, use [the fleet cutover](fleet-vlan30.md).
**Impact:** applications using worker storage will be offline. Six healthy Longhorn volumes had one running replica on each worker at inspection. Five volumes were attached on Huge and one on Minotaur. Both instance-manager disruption budgets reported zero allowed disruptions. Keep the K3s API and both Proxmox consoles available throughout. Both workers can move together after the applications have stopped and all volumes are detached.

| VM / owner | NIC / MAC | Old IP | Proposed Blip reservation | Pi-hole machine name |
|---|---|---|---|---|
| 104 Huge / Deep Six | ens18 / BC:24:11:7A:DF:A6 | 192.168.63.23 | 192.168.30.23 | huge.lab |
| 106 Minotaur / Endgame | ens18 / BC:24:11:47:55:7A | 192.168.63.25 | 192.168.30.25 | minotaur.lab |

Both guests use **/etc/netplan/90-ansible.yaml**. Neither VM showed a Cloud-Init drive or ipconfig0. Use guest Netplan for this move. Preserve both disks, node names, MACs, node passwords, and Longhorn data paths. The two proposed addresses are outside the observed dynamic pool. Check leases, reservations and static allocations before reserving.

## Before the outage

1. **Monitoring and DNS.** Deploy the reviewed Tantrum Prometheus target and Pi Caddy changes while both machine names still resolve to their old IPs. On Tantrum fast-forward its clean main checkout; Prometheus watches its target file. In Arcane → rpivn-edge → caddy, enable Sync Files, sync and redeploy. Record current worker target health (Huge 9100 previously failed). Merge the inventory PR in this window; pull main on the admin/Ansible controller. Run commands below from its `ansible/` directory. Keep current Pi-hole A records until the new leases are verified.
2. **Blip → Services → Dnsmasq DNS & DHCP → Hosts.** Add the two MAC reservations from the table. Save and Apply. SERVER VLAN 30 must offer gateway `192.168.30.1` and Pi-hole `192.168.63.102`. Confirm VLAN 30 on both Newifi host ports and Proxmox bridges. Keep the ISP router untouched.
3. **Blip → Firewall → Aliases.** Add two Host(s) aliases: `K3sWorkers30` = 192.168.30.23 and 192.168.30.25; `K3sOldNodes` = 192.168.63.20, 192.168.63.21 and 192.168.63.67. Apply. In Firewall → Rules, import [workers-vlan30-rules.csv](workers-vlan30-rules.csv) and Apply. Expect five rules with prefix **Workers VLAN30**. One transition rule allows those two workers to initiate TCP to the old LAN (API, authentication, PostgreSQL, metrics and other service dependencies). VXLAN UDP 8472 is restricted to cluster peers, both directions. The other rules cover old nodes → kubelet TCP 10250 and Pi → worker metrics TCP 9100. Existing SERVER DNS TCP/UDP 53, public HTTPS and ADMIN laptop SSH rules still apply. Check host firewalls too. If enabled workloads use other protocols, check actual blocked flows; e.g. verify NTP UDP 123 to the configured time source. Tantrum scrapes the new workers directly on the same VLAN.
4. **Route both ways without translating the overlay.** Verify Blip WAN still owns 192.168.63.108 and plan for its DHCP lease throughout the migration. On Tombstone and Whyachi add the following two routes; add them to Biteforce before bringing it back. The default gateway remains the ISP. Add them on the Pi too for its dashboard, using wlan0 if still on the old Wi-Fi. Skip a route already selecting the correct next hop. Preserve any previous route when resolving conflicts.
   ```bash
   sudo ip route add 192.168.30.23/32 via 192.168.63.108 dev ens18
   sudo ip route add 192.168.30.25/32 via 192.168.63.108 dev ens18
   ip route get 192.168.30.23
   ip route get 192.168.30.25
   ```
   These commands last until reboot. For durable routing, first secure a stable Blip next hop; add the same /32 routes beside the existing Netplan routes on each legacy control plane and in the Pi's active NetworkManager profile, then verify after reboot. During the window recheck after any reboot of a legacy peer. **OPNsense → Firewall → NAT → Outbound:** if automatic WAN NAT matches worker-to-peer traffic, use Hybrid mode retaining automatic rules. Put a WAN IPv4 **Do not NAT** rule above matching NAT for source K3sWorkers30, destination K3sOldNodes, protocol any. Keep ordinary internet NAT. Check that a WAN-side capture to a physical control-plane address shows the real worker IP. A successful HTTPS request alone cannot prove VXLAN return routing.
5. **Set the K3s API service name on both workers.** Pi-hole already resolves `kube-vip.lab` to the API VIP, and the cluster certificate includes that name. On Huge and Minotaur, verify the lookup and certificate **before editing**:
   ```bash
   getent ahostsv4 kube-vip.lab
   sudo curl --cacert /var/lib/rancher/k3s/agent/server-ca.crt --max-time 5 -fsS -o /dev/null -w '%{http_code}\n' https://kube-vip.lab:6443/cacerts
   ```
   Expect `192.168.63.69` and HTTP `200` from each worker. Stop here if either fails. Then back up the existing files and replace only the K3S_URL line:
   ```bash
   sudo install -d -m 700 /root/worker-vlan30
   sudo cp -np /etc/netplan/90-ansible.yaml /root/worker-vlan30/network.before
   sudo cp -np /etc/systemd/system/k3s-agent.service.env /root/worker-vlan30/agent.before
   sudo sed -i "s|^K3S_URL=.*|K3S_URL='https://kube-vip.lab:6443'|" /etc/systemd/system/k3s-agent.service.env
   sudo grep '^K3S_URL=' /etc/systemd/system/k3s-agent.service.env
   ```
   Expect `K3S_URL='https://kube-vip.lab:6443'`. Keep the token private. The next agent start reads this setting. Inspect any node-ip or flannel-iface overrides for a pin to the old address. Retain the working ens18 name.
6. **Stage DHCP on both workers** using their consoles. This validates a candidate in isolation; the running configuration changes in the outage step. If the live file has acquired additional NICs, custom routes or IPv6 settings since inspection, preserve those when building the candidate.
   ```bash
   sudo install -d -m 700 /root/worker-vlan30/stage/etc/netplan
   printf '%s\n' 'network:' '  version: 2' '  ethernets:' '    ens18:' '      dhcp4: true' |
     sudo tee /root/worker-vlan30/stage/etc/netplan/90-ansible.yaml >/dev/null
   sudo chmod 600 /root/worker-vlan30/stage/etc/netplan/90-ansible.yaml
   sudo netplan generate --root-dir /root/worker-vlan30/stage
   ```

## One outage for both workers

1. Use the direct VM consoles and run kubectl from Tombstone (`sudo k3s kubectl` or an authorized admin context). Verify `kubectl get --raw='/readyz?verbose'` and `kubectl get nodes -o wide`. Biteforce was already NotReady/cordoned; keep both remaining control planes up. Confirm recent restorable worker/data backups **outside these two workers**, sufficient free storage, and the original HA state for both. Pause automatic GitOps reconciliation for the affected apps if it would undo maintenance. Record original controller replica counts, suspended CronJobs, node schedulability, and current deployment owners before scaling.
2. **Stop writes and detach storage.** At inspection the six PVC consumers were the Coder workspace in coder-workspaces, Kanboard, Prometheus Agent WAL, pgAdmin, postgres/postgres and Stremio. Stop the workspace through Coder; stop database writers before PostgreSQL. Check the current list for changes. Record counts with `kubectl get deploy,sts -A -o custom-columns='NS:.metadata.namespace,TYPE:.kind,NAME:.metadata.name,REPLICAS:.spec.replicas'`. Scale the confirmed controllers with the following commands and suspend jobs/other consumers that might reattach a PVC:
   ```bash
   kubectl -n kanboard scale deployment/kanboard --replicas=0
   kubectl -n stremio scale deployment/stremio --replicas=0
   kubectl -n postgres scale deployment/pgadmin --replicas=0
   kubectl -n monitoring scale statefulset/prometheus-agent --replicas=0
   kubectl -n postgres scale statefulset/postgres --replicas=0
   kubectl -n longhorn-system get volumes.longhorn.io -o custom-columns='VOLUME:.metadata.name,STATE:.status.state'
   ```
   **Every volume must reach detached.** If one stays attached, inspect the consuming pod or Longhorn attachment and stop its owner normally. Preserve PVCs/WAL, PDBs and replicas. Quiesce any other worker-local state discovered in preflight. Cordon both with `kubectl cordon minotaur huge`. Keep the control-plane recovery path open; worker-hosted ingress and apps may be unavailable.
3. In **each worker console** install the candidate as next-boot configuration:
   ```bash
   sudo install -m 600 /root/worker-vlan30/stage/etc/netplan/90-ansible.yaml /etc/netplan/90-ansible.yaml
   sudo netplan generate
   ```
   In **Datacenter → HA** request **stopped** for VMs 104 and 106 and wait until both are stopped. On each VM select **Hardware → net0**, set **VLAN Tag 30**, keep vmbr0/MAC/Firewall, Disconnect unchecked. Request **started** for both via HA. No guest `ens18.30` interface is needed.
4. On each console run `ip -br -4 addr show ens18`, `ip -4 route show default`, `resolvectl dns ens18`, and the command below. Expect the exact reservation, .30.1 gateway, .63.102 DNS and HTTP 200. Update Pi-hole's two existing A records to the new IPs. From the controller check `getent ahostsv4 huge.lab minotaur.lab` (or query each separately) and open a fresh SSH session to each by name.
   ```bash
   sudo curl --cacert /var/lib/rancher/k3s/agent/server-ca.crt --max-time 5 -sS -o /dev/null -w '%{http_code}\n' https://kube-vip.lab:6443/cacerts
   sudo systemctl is-active k3s-agent
   ip -d link show flannel.1
   ```
5. On Tombstone, `kubectl get nodes -o wide` must show both original names **Ready** with their new InternalIPs (cordoned is expected). Check control-plane and worker annotations for `flannel.alpha.coreos.com/public-ip` and `ip -d link show flannel.1` on each worker for its new local address. If wrong, inspect `journalctl -u k3s-agent -b`, actual agent flags, routes and firewall captures. Keep the existing node objects and identities.
6. **Test the overlay in each direction before restoring apps.** For example use disposable HTTP pods on Huge, Minotaur and Whyachi with the Kubernetes commands below. Run in a namespace allowing the test traffic and image; substitute an available approved image with busybox httpd/wget if needed.
   ```bash
   kubectl create namespace worker-vlan-check
   for n in huge minotaur whyachi; do
     kubectl -n worker-vlan-check run "http-$n" --image=busybox:1.36 \
       --overrides="{\"spec\":{\"nodeName\":\"$n\"}}" --restart=Never \
       --command -- sh -c 'mkdir -p /tmp/www && hostname >/tmp/www/index.html && exec httpd -f -p 8080 -h /tmp/www'
   done
   kubectl -n worker-vlan-check wait --for=condition=Ready pod --all --timeout=120s
   for n in huge minotaur whyachi; do
     ip=$(kubectl -n worker-vlan-check get pod "http-$n" -o jsonpath='{.status.podIP}')
     for from in huge minotaur whyachi; do
       kubectl -n worker-vlan-check exec "http-$from" -- wget -T 4 -qO- "http://$ip:8080" || break 2
     done
   done
   kubectl -n worker-vlan-check exec http-huge -- nslookup kubernetes.default.svc.cluster.local
   kubectl -n worker-vlan-check exec http-minotaur -- nslookup auth.lab
   ```
   Expect **nine replies** matching each destination hostname plus both DNS answers. A timeout across VLANs with the VIP still reachable means check VXLAN UDP 8472 on both interfaces, no-NAT and return routes. Delete the uniquely named test namespace after checks.
7. **Restore service.** Uncordon Huge and Minotaur. Wait for Longhorn nodes/disks, CSI and instance managers to become ready. Restore recorded replica counts (database first, wait for readiness, then applications and their writers); restart the Coder workspace via its owner and resume GitOps/jobs. Verify all six volumes attached to the expected consumers, healthy with a running replica on each worker. Test existing data through the real applications and ensure a new database write/read works. Check ingress from the actual client including Tailscale after its proxies recover. Confirm no unexplained Pending/CrashLoop pods. Verify the Agent WAL is on its original PVC and central timestamps advance again.
8. From updated main on the admin controller, apply the existing exporter role to both: `ansible-playbook playbooks/node-exporter/main.yml --limit workers -e @secrets/vault.yml --ask-vault-pass`. Confirm all four worker targets (ports 9100/2021) UP on Tantrum, fresh worker logs and both Pi dashboard rows. Verify Pi → workers using `curl -fsS http://huge.lab:9100/metrics -o /dev/null` and repeat for minotaur. Preserve cluster routing and VXLAN rules while control planes are still on the old LAN.

## Rollback

If either VM lacks its lease, the API/overlay fails, or Longhorn cannot restore data health within your maintenance window, stop the rollout. If writers have resumed, quiesce them and detach again first. Via each VM console restore `/root/worker-vlan30/network.before` to `/etc/netplan/90-ansible.yaml` with mode 600. Cleanly stop both through HA, clear both net0 VLAN tags, and restart. Verify old IPs (.63.23 and .63.25), default .63.1, DNS and HTTP 200 at `https://kube-vip.lab:6443/cacerts` using the worker CA as above. Keep `K3S_URL=https://kube-vip.lab:6443` on rollback. The previous Valkyrie bootstrap endpoint refused connections. Restore the old Pi-hole A records, old inventory addresses, and run the exporter role after DNS converges. The name-based monitoring files work on either VLAN. Repeat node/IP, overlay, storage and application checks, uncordon as appropriate, and resume GitOps. Remove only this wave's routes/NAT/rules after rollback if unused. Do not delete nodes, PVCs or Longhorn replica directories to fix a network timeout.
