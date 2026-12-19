## Notes
Stopping a workspace preserves the PVC; **deleting a workspace deletes its PVC**.

## Create the database and role once

```bash
# Uses the existing admin identity inside PostgreSQL; no credential export.
kubectl -n postgres exec -it postgres-0 -- \
  sh -c 'exec psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -v ON_ERROR_STOP=1'
```

At the `psql` prompt:

```sql
CREATE ROLE coder_user LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION;
\password coder_user

-- Enter a new password at the hidden prompts; retain it in Infisical.

CREATE DATABASE coder OWNER coder_user;
REVOKE ALL ON DATABASE coder FROM PUBLIC;
GRANT CONNECT, TEMPORARY ON DATABASE coder TO coder_user;
\connect coder

REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT ALL ON SCHEMA public TO coder_user;
\quit
```

## Shared workspace access

```mermaid
flowchart TD
  Browser["Browser opens the VS Code hostname"]
  DNS["Blip Unbound DNS"]
  Traefik["Traefik LAN VIP at 192.168.30.210"]
  Coder["Coder checks workspace sharing permissions"]
  Editor["VS Code Browser in the owner's running workspace"]

  Browser -->|"1. Look up the editor hostname"| DNS
  DNS -->|"2. Reply with 192.168.30.210"| Browser
  Browser -->|"3. Connect over HTTPS using the editor hostname"| Traefik
  Traefik -->|"4. Use the *.coder.lab route"| Coder
  Coder -->|"5. Forward the allowed user's connection"| Editor
```

### Configure wildcard DNS in Blip

In OPNsense, add 2 records with 
- `coder.lab` for  coder dashboard
- `*.coder.lab`: host = `*`, domain = `coder.lab`, and address = `192.168.30.210` (Traefik's LAN VIP)

```bash
# Verify the workspace subdomain includes the LAN VIP
dig @192.168.40.1 coder.lab A +short
dig @192.168.40.1 test.coder.lab A +short
```

The editor URL should be under `*.coder.lab`.

The wildcard Ingress sends editor requests to Coder. cert-manager issues its certificate from the existing `homelab-root-ca-v1-issuer` ClusterIssuer. The collaborator's browser needs to trust the `homelab-root-v1.crt`
