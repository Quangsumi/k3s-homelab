# Homelab DNS inside Kubernetes

Pods resolve Kubernetes Services through CoreDNS. The standalone
`coredns-custom` ConfigMap forwards `.lab` queries to Blip Unbound at
`192.168.40.1` on TCP and UDP 53. Unbound serves the LAN names for identity,
secrets and telemetry. Other queries follow the packaged CoreDNS configuration.

K3s imports the custom `*.server` files. Apply the ConfigMap with
`kubectl apply -f infrastructure/dns/05-coredns-custom.yaml` and check the
reload log and a `.lab` lookup from a pod. The K3s-managed main ConfigMap
stays under the packaged addon. Keep two CoreDNS replicas on separate
available nodes where possible and recheck them after addon updates.
