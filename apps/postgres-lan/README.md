# PostgreSQL from the LAN

The opt-in overlay adds `pg-k3s.lab:5432` at the proposed MetalLB address
`192.168.30.211`. Traffic goes directly to PostgreSQL, which presents its
own certificate. The base Argo CD path still renders the current deployment.
To enable LAN service, render this overlay in place of the base in the
existing Argo CD app. The PostgreSQL StatefulSet and volume are reused.

1. Reserve the proposed VLAN 30 IP and confirm it is free. Have the intended
   hostname resolve to that IP before clients use TLS hostname verification.
2. Provision the TLS Secret `postgres-lan-tls` in namespace `postgres` with
   `tls.crt` for `pg-k3s.lab` and `tls.key`. Keep the private key outside Git.
   The overlay mounts the root-owned key with group read access for the
   StatefulSet's existing fsGroup 999.
3. Replace the documentation IP in both the NetworkPolicy and the HBA ConfigMap.
   Set the actual database and login role. The overlay's HBA checks those
   LAN-specific rules first, then includes the existing rules on the PVC.
   Check `SHOW hba_file;` in the base deployment before selecting the overlay
   to confirm that the include matches its current file location.
4. Render with `kubectl kustomize apps/postgres-lan`. During rollout test both
   an existing app and an approved LAN client. From the LAN, check
   `SELECT inet_client_addr();` and confirm plaintext and unapproved clients
   fail, including an unapproved peer on VLAN 30. Verify the NetworkPolicy
   controller enforces the source allowlist on the MetalLB path.
   After changing HBA rules, reload PostgreSQL once the mounted file updates.

An existing Coder client can keep using
`postgres.postgres.svc.cluster.local:5432` with `sslmode=disable` under the
original HBA rules. A LAN client uses the lab CA and verifies the hostname:

```
psql 'host=pg-k3s.lab port=5432 dbname=appdb user=app_login sslmode=verify-full sslrootcert=/path/to/lab-ca.crt'
```

For occasional admin access use
`kubectl -n postgres port-forward svc/postgres 15432:5432`.
