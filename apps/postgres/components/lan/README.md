# PostgreSQL LAN mTLS

```mermaid
flowchart LR
    Client["Approved LAN client"] -->|"mTLS · TCP 5432"| VIP["MetalLB · 192.168.30.211"]
    VIP --> Pod["PostgreSQL StatefulSet"]
    Internal["pgAdmin & K3s apps"] -->|"ClusterIP"| Pod
```

Self-contained Kustomize `Component` for LAN mTLS access (`pg.k3s.lab:5432`):

- [external-secret.yaml](external-secret.yaml) — `tls.crt` and `tls.key` from Infisical.
- [service.yaml](service.yaml) — MetalLB `LoadBalancer` Service.
- [network-policy.yaml](network-policy.yaml) — Allows TCP 5432 from approved LAN client CIDRs.
- [pg_hba.conf](pg_hba.conf) — Generated into ConfigMap `postgres-lan-hba` via `configMapGenerator`.
- [tls-patch.yaml](tls-patch.yaml) — Patches `sts/postgres` to stage `tls.crt`/`tls.key` from `postgres-lan-tls`, mount `homelab-outbound-trust` (`ca-bundle.pem`) for client cert verification, enable `ssl=on`, and load `/run/postgres-lan/pg_hba.conf`.

The MetalLB `IPAddressPool` (`192.168.30.211/32`) and `L2Advertisement` are
managed centrally in `infrastructure/metallb`.

`homelab-outbound-trust` is distributed by `pki/10-homelab-outbound-trust.yaml`.

## Prerequisites

1. **Reserve IP & DNS:** 
  - `192.168.30.211` is reserved outside DHCP on
     VLAN 30 and point `pg.k3s.lab` to `192.168.30.211`. 
  - Sync `infrastructure/metallb` and `pki/` so `postgres-lan` pool and `homelab-outbound-trust` ConfigMap are active.
2. **Infisical server TLS secrets:** 
  - Issue a server leaf cert for `pg.k3s.lab` (Server Auth) in Infisical and store 2 keys in Infisical's `shared` environment:

   | Infisical key | Secret key | Contents |
   | --- | --- | --- |
   | `/postgres/LAN_TLS_CRT` | `tls.crt` | PostgreSQL server leaf + chain |
   | `/postgres/LAN_TLS_KEY` | `tls.key` | Matching server private key |

  initContainer `stage-postgres-lan-tls` copies these into a memory-backed `emptyDir` owned by `postgres:postgres` (`0600`). 
  
  Recreate the pod after rotating the that cert. 
  
  Client CA verification reads `ca-bundle.pem` directly from `ConfigMap/homelab-outbound-trust`.

3. **Verify `pg_hba.conf` & CIDRs:** 
- Run `SHOW hba_file;` should returns `/var/lib/postgresql/data/pgdata/pg_hba.conf`. 
- Keep the approved client CIDRs
   in sync across `service.yaml`, `network-policy.yaml`,
   and `pg_hba.conf`.
4. **Create LAN role & client cert:**

   ```sql
   CREATE ROLE k3s_lan_group NOLOGIN;
   CREATE ROLE wiki_user LOGIN;
   SET password_encryption = 'scram-sha-256';
   \password wiki_user
   GRANT k3s_lan_group TO wiki_user;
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
psql 'host=pg.k3s.lab port=5432 dbname=postgres user=wiki_user sslmode=verify-full sslrootcert=homelab-root-v2.crt sslcert=wiki-user-fullchain.crt sslkey=wiki-user.key' \
  -c 'SELECT inet_client_addr(), ssl, client_dn FROM pg_stat_ssl WHERE pid = pg_backend_pid()'
```

Expected: 
- Approved source IP, `ssl = t`, and `client_dn` matching `wiki_user`.
- Confirm connections fail without a client cert, with `sslmode=disable`, and from unapproved VLAN 30 hosts. 
- Confirm existing in-cluster apps and pgAdmin still connect.

## Disable LAN access

Remove `components/lan` from `overlays/shared/kustomization.yaml`
and prune only the removed LAN in Argo CD.
