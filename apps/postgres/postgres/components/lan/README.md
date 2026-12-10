# PostgreSQL LAN mTLS

```mermaid
flowchart LR
    Client["Approved LAN client"] -->|"mTLS · TCP 5432"| VIP["MetalLB · 192.168.30.211"]
    VIP --> Pod["Existing PostgreSQL StatefulSet"]
    Internal["pgAdmin and K3s apps"] -->|"Existing ClusterIP"| Pod
```

The proposed endpoint is `pg-k3s.lab:5432`. PostgreSQL terminates TLS and
checks the client certificate and SCRAM password. MetalLB forwards to the
same StatefulSet and Longhorn volume that the ClusterIP uses. The LAN
endpoint has no allocated NodePort and uses local traffic policy to preserve
the client IP. The dev Traefik TCP route is retained.

## Before selecting the overlay

1. Confirm `192.168.30.211` is free on VLAN 30 and reserve it outside DHCP.
   Arrange for `pg-k3s.lab` to resolve to that address from the clients.
2. In Infisical, issue a server leaf for `pg-k3s.lab` with Server Auth. Store
   the following files in a Secret named `postgres-lan-tls` in namespace
   `postgres` using your existing secret-management workflow. Keep the
   private key outside Git.

   | Secret key | Contents |
   | --- | --- |
   | `tls.crt` | PostgreSQL server leaf followed by its issuing intermediate |
   | `tls.key` | Matching server private key |
   | `client-ca.crt` | Public Homelab Root CA v2 PEM for checking client certificates |

   The init container copies the files to a memory-backed volume, owned by
   the PostgreSQL user. Recreate the pod after rotating the Secret so it
   copies the replacement files.
3. Confirm `SHOW hba_file;` on the existing instance returns
   `/var/lib/postgresql/data/pgdata/pg_hba.conf`. The overlay prepends the
   LAN checks and includes that original file for current apps. Review the
   approved sources in dev’s [Service patch](../../overlays/dev/lan-service.patch.yaml),
   [NetworkPolicy](../../overlays/dev/lan-client-access.yaml), and
   [HBA](../../overlays/dev/hba.yaml). All three must list the same addresses. The two initial addresses match
   the named workstation sources used for Fusion.
4. Create the PostgreSQL group and a dedicated login on this instance. The
   group has no password. The login's password is separate from its client
   certificate. Run as a PostgreSQL administrator and skip existing roles.

   ```sql
   CREATE ROLE fusion_lan_group NOLOGIN;
   CREATE ROLE wiki_user LOGIN;
   SET password_encryption = 'scram-sha-256';
   \password wiki_user
   GRANT fusion_lan_group TO wiki_user;
   GRANT CONNECT ON DATABASE postgres TO wiki_user;
   ```

   Issue a separate Infisical leaf with Client Auth and `CN=wiki_user`.
   Give the client that chain, its matching private key, and the public
   Homelab root for server verification. Group membership only permits the
   connection rule to match. Database privileges govern what the login can
   access after authentication.

## Review and verify

Render the dev overlay locally:

```sh
kubectl kustomize apps/postgres/postgres/overlays/dev
```

After review and preparation, sync `apps/postgres/postgres/overlays/dev` on the
existing PostgreSQL Argo CD Application. This restarts the PostgreSQL pod
to load TLS. Keep the same app and volume.

From an approved source and with the client key mode set to `0600`:

```sh
psql 'host=pg-k3s.lab port=5432 dbname=postgres user=wiki_user sslmode=verify-full sslrootcert=homelab-root-v2.crt sslcert=wiki-user-fullchain.crt sslkey=wiki-user.key' \
  -c 'SELECT inet_client_addr(), ssl, client_dn FROM pg_stat_ssl WHERE pid = pg_backend_pid()'
```

Expect the approved source address, `ssl = t` and a client DN for
`wiki_user`. Check the effective HBA with `pg_hba_file_rules`. Repeat
without a client cert, with `sslmode=disable`, and from an unapproved source
including a VLAN 30 peer. All three attempts should fail. Verify pgAdmin
and the existing app connections from inside K3s. To withdraw LAN access,
remove the LAN component, its Service patch, and the dev LAN HBA,
NetworkPolicy and MetalLB resources. Review the resulting Argo CD diff.
Prune only the LAN resources being withdrawn. Keep the namespace,
StatefulSet and PVC.
