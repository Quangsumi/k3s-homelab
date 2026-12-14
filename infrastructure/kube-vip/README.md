## Notes:
`192.168.63.69` is not a permanent IP assigned to one VM. It is a virtual IP that can move from 1 VM to another.

```
Laptop
  |
  | kubectl -> https://192.168.63.69:6443
  v
kube-vip VIP
  |
  v
one healthy control-plane API server
  |
  v
Kubernetes API
```

## tls-san

```sh
# on control-plane /etc/rancher/k3s/config.yaml
# 
write-kubeconfig-mode: "0644"   # non-root users can use kubeconfig without sudo
cluster-init: true              # init cluster multi nodes + etcd (default is sqlite)
kube-apiserver-arg:
  - "authentication-config=/etc/rancher/k3s/authentication.yaml"
tls-san:
  - "192.168.63.69"
  - "kube-vip.lab"
```

`tls-san` tells k3s to include `192.168.63.69` and `kube-vip.lab` in the certificate. Then the certificate contains:
```
Subject Alternative Names:

IP: 127.0.0.1
IP: 192.168.63.20
IP: 192.168.63.21
IP: 192.168.63.22
IP: 192.168.63.69    <-- added by tls-san
IP: kube-vip.lab     <-- added by tls-san
DNS: kubernetes
DNS: kubernetes.default
...
```

When laptop connect to `https://192.168.63.69:6443`. API Server send TLS cert for `https://192.168.63.69`. Laptop check the cert if it's valid based on `kubeconfig` on laptop.

If only configured kube-vip deployment: 
`192.168.63.69` exists, traffic reaches API server but TLS reject it because `192.168.63.69` not included in tls-san.

If only configured tls-san on k3s: 
k3s certificate accepts `192.168.63.69` but nobody owns `192.168.63.69` so connection fails.
