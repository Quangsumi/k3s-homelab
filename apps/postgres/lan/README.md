# PostgreSQL from the LAN

Proposed endpoint `pg-k3s.lab:5432` on MetalLB address `192.168.30.211`.
This directory is outside the PostgreSQL Argo CD app's resource list. The
existing ClusterIP and Traefik route continue to serve their current clients.

Before enrolling this bundle in GitOps:

1. Reserve the proposed VLAN 30 IP outside DHCP and confirm it is free.
2. Configure PostgreSQL TLS with a certificate for `pg-k3s.lab`. On the existing
   database, put client-specific HBA rules ahead of broader rules. For each
   approved source, use `hostnossl all all CLIENT_IP/32 reject` followed by
   `hostssl DB APP_ROLE CLIENT_IP/32 scram-sha-256` and
   `host all all CLIENT_IP/32 reject`. Reload the rules and keep credentials
   and TLS private keys in secrets. Keep existing in-cluster client rules.
3. Replace the documentation address in the NetworkPolicy with approved client
   IPs. On Blip, allow those routed clients to the VIP on TCP 5432, audit
   broader pass rules, and add an Unbound record for `pg-k3s.lab`.
4. Render with `kubectl kustomize apps/postgres/lan`. In the eventual rollout,
   test from approved and unapproved clients, including VLAN 30. Use
   `sslmode=verify-full` with the lab CA. Check `SELECT inet_client_addr();`
   and confirm a connection with `sslmode=disable` fails. Local traffic policy
   targets only the node with the PostgreSQL pod. If the observed source differs
   from the allowlist, resolve that before enrolling additional clients.

For occasional admin access run
`kubectl -n postgres port-forward svc/postgres 15432:5432` and connect to
`127.0.0.1:15432`.
