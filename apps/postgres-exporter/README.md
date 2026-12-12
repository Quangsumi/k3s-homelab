# PostgreSQL exporter

Optional [Argo CD Application](argocd-app.yaml) that deploys
`postgres-exporter` into the `dev-postgres-exporter` namespace. The PostgreSQL
`shared` overlay allows this namespace's pod to connect on TCP 5432.

## Configuration

- In Infisical (`dev` environment), set `/dev-postgres-exporter/DATA_SOURCE_URI`
  host to `postgres.postgres.svc.cluster.local:5432` (keep existing database and
  options).
- Credentials come from `/dev-postgres-exporter/DATA_SOURCE_USER` and
  `/dev-postgres-exporter/DATA_SOURCE_PASS` via `ClusterSecretStore/infisical-dev`.
- Prometheus scrape configs target `postgres-exporter.dev-postgres-exporter.svc.cluster.local:9187`.

This app is stateless (no PVC). If an older exporter exists in `postgres`,
verify the new scrape target before removing the old Deployment.
