## Read-only token for homelab-dashboard to get metrics from K3s

~~~sh
# Create a read-only SA homelab-dashboard
kubectl --context kube-vip apply -f deploy/kubernetes-rbac.yaml
~~~

~~~sh
# Create short-lived token for SA  homelab-dashboard, 
# replace it in the Pi env file
kubectl --context kube-vip -n kube-system create token homelab-dashboard --duration=24h
~~~

~~~sh
# Optional: persistent and non-expiring token Secret.
# Delete the Secret to revoke a persistent token.
# 
kubectl --context kube-vip apply -f deploy/kubernetes-persistent-token.optional.yaml
kubectl --context kube-vip -n kube-system get secret homelab-dashboard-token -o jsonpath='{.data.token}' | base64 --decode
~~~

~~~sh
# Verify the ServiceAccount's permissions.
# Expected answers: yes, yes, no.
# 
kubectl --context kube-vip auth can-i list nodes --as=system:serviceaccount:kube-system:homelab-dashboard
kubectl --context kube-vip auth can-i list nodes.metrics.k8s.io --as=system:serviceaccount:kube-system:homelab-dashboard
kubectl --context kube-vip auth can-i list secrets --as=system:serviceaccount:kube-system:homelab-dashboard
~~~
