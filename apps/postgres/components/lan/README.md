# PostgreSQL LAN mTLS Component

```mermaid
flowchart LR
    Client["Approved LAN client"] -->|"mTLS · TCP 5432"| VIP["MetalLB · 192.168.30.211"]
    VIP --> Pod["PostgreSQL StatefulSet"]
    Internal["pgAdmin & K3s apps"] -->|"ClusterIP"| Pod
```

This reusable Kustomize `Component` adds the generic LAN mTLS plumbing:

- [service.yaml](service.yaml) — MetalLB `LoadBalancer` Service (`loadBalancerClass: metallb.io/lan`, `allocateLoadBalancerNodePorts: false`, `externalTrafficPolicy: Local`).
- [tls-patch.yaml](tls-patch.yaml) — Patches `StatefulSet/postgres` to stage TLS certs from Secret `postgres-lan-tls`, enable `ssl=on`, and load `/run/postgres-lan/pg_hba.conf` from ConfigMap `postgres-lan-hba`.

Each overlay that enables this component supplies its own environment-specific:
1. MetalLB pool annotation/label and `loadBalancerSourceRanges` (e.g., [lan-service-patch.yaml](../../overlays/shared/lan-service-patch.yaml)).
2. `postgres-lan-hba` ConfigMap via `configMapGenerator` (e.g., [pg_hba.conf](../../overlays/shared/pg_hba.conf)).
3. LAN ingress `NetworkPolicy` (e.g., [network-policies.yaml](../../overlays/shared/network-policies.yaml)).

The MetalLB `IPAddressPool` (`192.168.30.211/32`) and `L2Advertisement` are
managed centrally in [infrastructure/metallb](../../../../infrastructure/metallb/).

## Prerequisites (`shared` overlay)

1. **Reserve IP & DNS:** Confirm `192.168.30.211` is reserved outside DHCP on
   VLAN 30 and point `pg-k3s.lab` to `192.168.30.211` for LAN clients. Sync
   `infrastructure/metallb` so the `postgres-lan` pool is active.
2. **Server TLS Secret:** Issue a server leaf cert for `pg-k3s.lab` (Server Auth)
   in Infisical and create Secret `postgres-lan-tls` in namespace `postgres`
   outside Git:

   | Secret key | Contents |
   | --- | --- |
   | `tls.crt` | PostgreSQL server leaf + issuing intermediate |
   | `tls.key` | Matching server private key |
   | `client-ca.crt` | Public Homelab Root CA v2 PEM for client cert verification |

   The `stage-postgres-lan-tls` initContainer copies these into a memory-backed
   `emptyDir` owned by `postgres:postgres` (`0600`). Recreate the pod after
   rotating the Secret.
3. **Verify `pg_hba.conf` & CIDRs:** Confirm `SHOW hba_file;` returns
   `/var/lib/postgresql/data/pgdata/pg_hba.conf`. Keep the approved client CIDRs
   in sync across the overlay's `lan-service-patch.yaml`, `network-policies.yaml`,
   and `pg_hba.conf`.
4. **Create LAN role & client cert:**

   ```sql
   CREATE ROLE fusion_lan_group NOLOGIN;
   CREATE ROLE wiki_user LOGIN;
   SET password_encryption = 'scram-sha-256';
   \password wiki_user
   GRANT fusion_lan_group TO wiki_user;
   GRANT CONNECT ON DATABASE postgres TO wiki_user;
   ```

   Issue an Infisical client leaf cert (Client Auth, `CN=wiki_user`) and provide
   the client with its fullchain, private key (`chmod 0600`), and Homelab Root CA.

## Verify

```sh
kubectl kustomize apps/postgres/overlays/shared
```

After syncing, test from an approved LAN client:

```sh
psql 'host=pg-k3s.lab port=5432 dbname=postgres user=wiki_user sslmode=verify-full sslrootcert=homelab-root-v2.crt sslcert=wiki-user-fullchain.crt sslkey=wiki-user.key' \
  -c 'SELECT inet_client_addr(), ssl, client_dn FROM pg_stat_ssl WHERE pid = pg_backend_pid()'
```

Expected: approved source IP, `ssl = t`, and `client_dn` matching `wiki_user`.
Confirm connections fail without a client cert, with `sslmode=disable`, and from
unapproved VLAN 30 hosts. Confirm existing in-cluster apps and pgAdmin still connect.

## Disable LAN access

Remove `- ../../components/lan`, `lan-service-patch.yaml`, the `postgres-lan-hba`
`configMapGenerator`, and the LAN `NetworkPolicy` from the overlay, then prune
only the removed LAN resources in Argo CD.
