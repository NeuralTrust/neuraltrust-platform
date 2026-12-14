# Observability and self-healing

The chart has two distinct OpenTelemetry collector roles.

## Umbrella OTel Collector

The umbrella collector is controlled by `global.observability.*` and is
available in hybrid and external modes. It receives component OTLP, scrapes
supported Prometheus endpoints, collects Kubernetes signals, redacts sensitive
payload attributes, and can export to hosted observability.

For local-only collection:

```yaml
global:
  observability:
    enabled: true
    hostedExport:
      enabled: false
```

The chart does not install Prometheus or Grafana. When
`global.monitoring.enabled: true` and the cluster exposes the matching CRDs,
the chart renders ServiceMonitor, PodMonitor, and PrometheusRule resources.

## Hybrid ClickStack OTLP egress (mandatory)

In hybrid mode, product OTLP is always on for the **metadata** class.
AgentGateway and TrustGuard read exporters from
`TELEMETRY_EXPORTERS_METADATA` / `TELEMETRY_EXPORTERS_RAW` as named exporter
lists (no `telemetry.yaml` ConfigMap; requires TrustGate v0.37.0+ /
TrustGuard v0.37.1+). Hybrid is `otlp` / `postgres`: metadata goes as plain
OTLP to a local ClusterIP Service (`clickstack-egress-collector`) on the
DataAgent pod, and raw payloads stay in local Postgres for DataAgent. The
sidecar exchanges the DataAgent enrolment JWT for a short-lived OTLP access
token and exports to the hosted (or customer-central) telemetry endpoint.
There is no hybrid raw-OTLP dual-write and no hybrid opt-out
(`global.clickstack.enabled` / `egress.enabled` are rejected). Air-gapped or
local-only product telemetry requires `global.deploymentMode: external`.

The sidecar's destination is `https://telemetry.<domain>` where `<domain>` is
`global.controlPlane.domain` when set, otherwise the NeuralTrust host for
`global.saasRegion` (`telemetry.neuraltrust.ai` / `telemetry.us.neuraltrust.ai`).
Override a single install with `global.clickstack.egress.endpoint` or
`global.controlPlane.telemetryUrl`. To rename the local Service, set
`global.clickstack.egress.fullnameOverride` (`nameOverride` is read as a
fallback); the products' and watchdog's OTLP endpoints and `NO_PROXY` follow it.

Watchdog follows the same topology with a **signal-neutral** `:4318` base
(products use a `/v1/logs` URL because their SDK uses `WithEndpointURL`). In
hybrid with a DataAgent egress Service, watchdog points at
`http://clickstack-egress-collector.<ns>.svc.cluster.local:4318` with no
`OPENTELEMETRY_AUTH_TOKEN`. Data-plane-only hybrid has no egress and therefore
no default watchdog OTLP endpoint — set `watchdog.telemetry.otlp.endpoint`
explicitly if needed.

## Operational telemetry (opt-in)

`global.observability.operationalTelemetry` (default `false`) controls
AgentGateway's and TrustGuard's **own** traces and metrics (server spans,
request rate, errors and latency), and in saas mode DataBridge's own metrics. This is separate from product telemetry
above, which is always on in hybrid. Neither signal carries prompt or response
payloads.

| Mode | Where it goes when enabled |
|---|---|
| hybrid | NeuralTrust, through `clickstack-egress-collector` with the enrolment credentials |
| external | the in-release `clickstack-collector`; it stays in your environment |
| saas | as external; DataBridge also honours `global.observability.collector.endpoint` |

It is off by default because in hybrid it leaves your cluster. We recommend
turning it on: it lets NeuralTrust support see your gateway's error rate and
latency directly, which usually shortens a support case.

Switching it on or off is a single upgrade, so it can be enabled just for the
length of a support case:

```bash
helm upgrade <release> <chart> --reuse-values \
  --set global.observability.operationalTelemetry=true   # or false
# or
ntctl upgrade --operational-telemetry=true --version <installed version>   # or false
```

Only the AgentGateway and TrustGuard pods roll, plus DataBridge in saas mode.

What renders when it is on:

- **AgentGateway** sets `OPS_TRACES_ENABLED`, `OPS_METRICS_ENABLED`,
  `OPS_TRACES_SAMPLING_RATIO` (`1.0`), `OPS_TRACES_PROBE_SAMPLING_RATIO`
  (`0.01`, for health and readiness routes) and full-URL
  `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` / `OTEL_EXPORTER_OTLP_METRICS_ENDPOINT`
  (`…:4318/v1/traces`, `/v1/metrics`). AgentGateway refuses to start with a
  signal enabled and no endpoint, so the chart always renders them together.
- **TrustGuard** (hybrid) sets `OPENTELEMETRY_ENABLED` and the scheme-less
  `OPENTELEMETRY_TRACES_ENDPOINT` / `OPENTELEMETRY_METRICS_ENDPOINT`
  (`clickstack-egress-collector.<ns>.svc.cluster.local:4318`; the SDK appends
  the signal path). External TrustGuard already exports these to the in-release
  collector, independently of this key.
- **DataBridge** (saas only) sets `OTEL_METRICS_ENABLED` and the base
  `OTEL_EXPORTER_OTLP_ENDPOINT` (the SDK appends `/v1/metrics`) in
  `databridge-config`: `global.observability.collector.endpoint` when set, else
  the in-release `clickstack-collector`, with `OTEL_EXPORTER_OTLP_HEADERS` from
  `clickstack-collector-secrets`. It pushes connection, disconnect,
  send-buffer, query and peer-forward series and `nt.service.uptime`. With
  `collector.autoDiscover: false` and no endpoint, nothing renders. DataBridge
  images that predate the exporter ignore both keys.

## ClickStack OTel Collector

The ClickStack collector is an external-mode component, not a replacement
for the umbrella collector. It receives product OTLP on ports 4317/4318 and
writes traces, metrics, and logs to ClickHouse.

It never renders in hybrid mode (hybrid uses the DataAgent-co-located egress
sidecar above). In external mode, DataCore reads the landed telemetry and
AlertEngine evaluates rules over it.

Watchdog in external mode uses
`http://clickstack-collector.<ns>.svc.cluster.local:4318` and mounts
`OTEL_EXPORTER_OTLP_HEADERS` from `clickstack-collector-secrets` — the same
raw token the collector enforces. It does **not** default to
`collector.neuraltrust.ai` or `neuraltrust-observability-token`.

## AlertEngine SIEM and integrations

AlertEngine is the supported external-mode alert and integration path. Its
worker:

- evaluates configured detection rules over ClickHouse telemetry
- stores alert state in its PostgreSQL database
- deduplicates findings
- forwards findings to configured SIEM and integration destinations

Disabling hosted observability export does not disable AlertEngine or the
ClickStack-to-ClickHouse pipeline.

## Common overlays

- `values-observability-self-hosted.yaml.example`: umbrella collector and
  Prometheus Operator resources, hosted export off

To export straight to hosted observability without running the umbrella
collector, leave `global.observability.enabled: false` and keep
`global.observability.hostedExport.enabled: true`.

## What detects a failure, and what only forwards signals

The chart ships **two independent detection mechanisms**, and both are **off by
default**. Knowing which one you are relying on matters, because they need
different things from you.

| | Mechanism | Switch (default) | Requires | Provides |
|---|---|---|---|---|
| 1 | `PrometheusRule` objects (`charts/*/templates/monitoring.yaml`) | `global.monitoring.enabled` (**false**) | a Prometheus Operator **you** run, with the `monitoring.coreos.com/v1` CRD | alert rules only — no evaluation, no delivery |
| 2 | watchdog checks (`charts/watchdog`) | `watchdog.enabled` (**false**) | a reachable ClickHouse via `watchdog.runner.clickstack` | detection, paging, and self-healing |

Mechanism 1 is an *integration*: the chart writes rule objects and your
Prometheus evaluates and routes them. Nothing in the chart evaluates them, and
they render only when the CRD exists, so on a cluster without the operator they
silently do not appear.

Mechanism 2 is the NeuralTrust-native path. It works in every deployment mode
because every mode either has a ClickHouse or ships its telemetry to one. It is
also the only mechanism that can restart a workload.

**A default install has no alerting from either path.** If you want alerting,
enable one deliberately. For most operators mechanism 2 is the better default —
it needs no extra infrastructure. Set:

```yaml
watchdog:
  enabled: true
  runner:
    clickstack:
      address: "clickhouse:9000"   # external / saas; hybrid has no local ClickHouse
      database: otel
```

In `hybrid` there is no in-cluster ClickHouse, so RED and freshness checks cannot
run locally — that telemetry reaches the NeuralTrust sink and is evaluated
centrally instead. Direct probe checks still work locally.

### Overlap is deliberate but narrow

Where both mechanisms cover the same condition, watchdog owns it. Deployment
liveness is the example: watchdog's `v2-deployment-health` check already covers
`agentgateway-proxy` and `trustguard-data-plane` (add `data-plane-api` to its
list when you opt in to it), and the
matching `PrometheusRule` alerts exist for operators whose paging already runs
through Prometheus. Enabling both simply gives you two notifications.

## Process self-observability by service and mode

This is telemetry about the *processes* — traces and metrics for troubleshooting
— and is distinct from the product event stream (`TELEMETRY_EXPORTERS_*`), which
carries evaluation results and is always on.

What each service is wired for, by deployment mode:

| Service | Wired in external / saas | Wired in hybrid |
|---|---|---|
| trustguard | yes — `OPENTELEMETRY_ENABLED=true` + traces/metrics endpoints | **no** — service name only |
| agentgateway | product-event OTLP only | product-event OTLP only |
| firewall | yes — derived endpoint, `OTEL_ENABLED` follows it | no — nothing resolves, so the SDK stays off |
| control-plane-api / app | yes — derived endpoint | n/a, neither renders in hybrid |
| data-plane-api | yes — derived endpoint | only if an endpoint is set |
| datacore, databridge, alertengine, dataagent | not wired | not wired |

Every wired service resolves the same way: an explicit
`global.observability.collector.endpoint` wins, and otherwise external and saas
**derive** the in-release collector at
`http://clickstack-collector.<namespace>.svc.cluster.local:4318`. Hybrid derives
nothing, because those components either do not render there, and the hybrid
egress collector carries enrolment-scoped product telemetry to SaaS rather than
a customer's own service logs.

Workloads sending to the derived endpoint also mount
`OTEL_EXPORTER_OTLP_HEADERS` from the `clickstack-collector-secrets` Secret. The
collector answers `401` on `:4318` without that bearer token, so an endpoint on
its own is not enough — the SDK would export into a rejection that shows up
nowhere. The token is mounted **only** for the derived endpoint; point these
services at your own collector and it is withheld, so you configure that
destination's auth yourself through the per-component settings.

### Turning it off

```yaml
global:
  observability:
    collector:
      autoDiscover: false   # leaves all four uninstrumented
```

An empty `endpoint` cannot mean "off": empty is the shipped default, and it is
what tells the chart to derive. `autoDiscover` is the opt-out.

### Why this is on by default

For three of the four it is ordinary self-observability, worth having where
something consumes it — watchdog RED and saturation checks, or your own
dashboards.

`control-plane-app` is different, and is the reason the default is on rather
than off. It is the only emitter of the platform audit trail: every audit event
leaves the console as an OTLP log record, and the Telemetry → Logs tab reads
them back through DataCore. With no endpoint the OTel pipeline never
initialises, the logger is a no-op, and those records are discarded inside the
process — so the tab renders "No logs yet" on a deployment that is otherwise
healthy, and the audit trail simply does not exist. That is a product feature,
not troubleshooting output, so it is not something to leave to an operator to
discover.

## Air-gapped external deployment

Use external mode, disable hosted export, and mirror all images:

```yaml
global:
  deploymentMode: "external"
  imageRegistry: "<registry>/neuraltrust"
  observability:
    hostedExport:
      enabled: false
```

The umbrella collector remains local. ClickStack continues writing to the
configured local or managed ClickHouse. AlertEngine continues evaluating and
forwarding to destinations reachable from the cluster.

---

<sup>**Looking for v1?** The legacy TrustGate/Kafka line ended at [v1.14.16](https://github.com/NeuralTrust/neuraltrust-platform/releases?page=3#release-v1.14.16) — install it with `--version ~1.14.0`.</sup>
