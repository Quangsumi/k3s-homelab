# DNS inside Kubernetes

Pods resolve Kubernetes Services through CoreDNS. 

`coredns-custom` ConfigMap forwards `.lab` and `quangsumi.dev` (split-horizon) queries to Blip Unbound at `192.168.40.1` on TCP and UDP 53. 

Other queries follow the packaged CoreDNS configuration.

K3s imports the custom `*.server` files. 
Apply the ConfigMap and check a `.lab` lookup from a pod. 

The K3s-managed main ConfigMap stays under the packaged addon. Keep two CoreDNS 
replicas on separate available nodes where possible and recheck them after addon updates.
