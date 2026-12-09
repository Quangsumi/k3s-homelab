# PostgreSQL stack

Argo CD deploys this directory as one application in namespace `postgres`.

| Directory | Contents |
| --- | --- |
| [postgres](postgres/) | Database StatefulSet, credential reference, Services and database access policy |
| [pgadmin](pgadmin/) | pgAdmin deployment, ingress, OIDC configuration and access policy |
| [postgres-exporter](postgres-exporter/) | Prometheus access policy and optional exporter deployment |

The [LAN mTLS setup](postgres/lan/README.md) adds a private MetalLB endpoint
to the same PostgreSQL instance when the existing Argo CD app selects
`apps/postgres-lan`.
