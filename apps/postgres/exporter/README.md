# PostgreSQL exporter

The optional [Argo CD Application](argocd-app.yaml) deploys the exporter
in `postgres-exporter`. Register the Application when ready to enable it.
The dev PostgreSQL overlay allows this namespace's exporter pod to connect
on TCP 5432.

Set the Infisical `/postgres-exporter/DATA_SOURCE_URI` host to
`postgres.postgres.svc.cluster.local:5432`. Keep the existing database and
connection options. The role and password still come from
`DATA_SOURCE_USER` and `DATA_SOURCE_PASS`. Both Prometheus scrape
configurations target `postgres-exporter.postgres-exporter.svc.cluster.local:9187`.

If an old exporter is running in `postgres`, verify the new scrape target
before removing the old deployment. This app has no data PVC.
