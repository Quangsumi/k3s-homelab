# CoreDNS on the control plane

The CoreDNS DaemonSet serves the existing kube-dns Service. It uses the
K3s addon’s CoreDNS service account, RBAC and base ConfigMap. The
coredns-custom ConfigMap forwards .lab to Blip at 192.168.40.1.

1. Start with the packaged CoreDNS addon installed.
2. Run [the control-plane network playbook](../../ansible/playbooks/control-plane-network/main.yml)
   on each control-plane host. K3s keeps existing addon resources when it
   sees the skip marker. Run this on returning servers before starting K3s.
3. Apply this directory with kubectl apply -k infrastructure/dns. Wait
   for the coredns-control-plane DaemonSet to be Ready and check kube-dns
   endpoints before scaling deployment/coredns to zero.
4. Test cluster and .lab DNS through the same kube-dns Service IP.

Keep the packaged Deployment at zero. To roll back, scale it up, wait
for endpoints, remove the DaemonSet and remove the skip markers. Review
the DaemonSet image and pod settings when upgrading K3s.
