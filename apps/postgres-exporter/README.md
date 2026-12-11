# PostgreSQL exporter

Optional [Argo CD Application](argocd-app.yaml) (`env: dev`) that deploys
`postgres-exporter` into the `dev-postgres-exporter` namespace. The PostgreSQL
`shared` overlay allows this namespace's pod to connect on TCP 5432.

## Configuration

- Set Infisical `/postgres-exporter/DATA_SOURCE_URI` host to
  `postgres.postgres.svc.cluster.local:5432` (keep existing database and options).
- Credentials continue to come from `DATA_SOURCE_USER` and `DATA_SOURCE_PASS`.
- Prometheus scrape configs target `postgres-exporter.dev-postgres-exporter.svc.cluster.local:9187`.

This app is stateless (no PVC). If an older exporter exists in `postgres`,
verify the new scrape target before removing the old Deployment.
