# Topology

`global.deploymentMode` is the only topology switch: `hybrid` (default),
`external`, `saas` or `dedicated`. [`architecture.md`](../architecture.md) and
[`saas-mode.md`](../saas-mode.md) describe the design; these are the rules
templates must keep.

## Hybrid

The data planes run in the cluster and the control planes stay in NeuralTrust
SaaS. Products are opt-in: set `global.products.trustgate`, `trustguard` or
`dataPlane`; at least one is required.

- One Postgres block (`global.postgresql`) and one Redis block (`global.redis`),
  in-cluster by default or external with `deploy: false` and a host. Every
  hybrid service shares `postgresql-secrets` and `redis-secrets`.
- No database init Job: the in-cluster Postgres starts with the configured user
  and database, and service migrations own their tables.
- Config-sync is on by default and supplies runtime configuration.
- Product telemetry leaves through the egress collector next to DataAgent, using
  its enrolment. There is no switch to turn it off; an air-gapped install uses
  `external`.
- ClickHouse does not deploy.

## External

Everything runs in the cluster, DataAgent excepted. Products are opt-out: an
unset `global.products.*` means on, and `false` removes it. Anything that exists
only for TrustGate checks `product.enabled "trustgate"`, not the mode.
Per-service database, Redis and cloud-identity settings stay valid; the
`global.postgresql` and `global.redis` connection fields must not replace them.

## Dedicated

One TrustGate or TrustGuard data plane per release, in a cluster that already
runs the control plane, Redis and an OTLP collector. `isHybrid` is true for it,
so hybrid-only resources also check `isDedicated`: no DataAgent, egress
collector, Postgres, `data-plane-api` or in-cluster Redis.
`templates/validate-values.yaml` fails closed on missing inputs. Hosts are exact,
never wildcards. See `values-dedicated.yaml.example`.

## Firewall

TrustGuard uses the hosted firewall unless `global.firewall.deploy` runs one in
the cluster or points it at one you operate.
