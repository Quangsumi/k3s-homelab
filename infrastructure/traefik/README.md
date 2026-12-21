# Traefik

Dashboard: <https://traefik.internal.quangsumi.dev/dashboard/>.

## Traces

`sampleRate: 1.0` records every new request. If an upstream application already
chose not to record a trace, Traefik follows that choice.

`addInternals: false` excludes Traefik's own services, such as health checks and
the dashboard.

```mermaid
flowchart LR
  R[Request] --> T[Traefik] --> A[Cluster application]
  T -. Traces .-> C["Tantrum Caddy:443"]
  C -->|"/v1/traces"| G[OTel gateway]
  G --> J[Jaeger]
```

Confirm Infisical `/traefik/OTEL_GATEWAY_APP_TOKEN` matches Tantrum's
   `otel-app-otlp-bearer-token` file. Store the raw token, without `Bearer `.
