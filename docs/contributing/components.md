# Components

Adding or materially changing a deployable component (a subchart, a parent-chart
workload or a new image) includes the automation below, in the same pull
request.

## Checklist

```
- [ ] scripts/release-images-markdown.sh: emit_row for every default image
- [ ] scripts/bump-images.sh: resolve, set_tag (maintainers mirror it in the image-bump workflow)
- [ ] a scenario in scripts/helm-render-tests/ (enable and disable, stable name, pull secret)
- [ ] Chart.yaml dependency, with a condition for an optional subchart
- [ ] CHANGELOG.md [Unreleased]; README component table if users see it
```

When it applies:

| When the component | Also update |
|---|---|
| exposes Prometheus metrics | `templates/otel-collector/configmap.yaml` scrape job, and its `monitoring.yaml` |
| should be probed or healed | a check in `charts/watchdog/values.yaml` |
| needs pre-created Secrets | `create-secrets.sh`, the Secret templates, `SECRETS.md` |
| is an optional add-on | a `values-*.yaml.example` |
| has non-semver image tags | a tag pattern for `resolve` in `scripts/bump-images.sh` |

The release notes and the image vulnerability report both read
`release-images-markdown.sh`, so do not list images anywhere else.

A new subchart gets an unprefixed root key (`foo:`), a fixed `fullnameOverride`,
an image helper and the shared pull-secret helper (see
[templates](templates.md)).

## Observability

- The in-chart OpenTelemetry Collector lives in `templates/otel-collector/` and
  is off unless `global.observability.enabled` is set. It exports nowhere
  outside the cluster by default; telemetry to NeuralTrust is always opt-in.
- Subcharts route OTLP to `global.observability.collector.endpoint` when it is
  set. Do not add per-subchart endpoint settings.
- Prometheus Operator resources render only when both
  `global.monitoring.enabled` is set and the cluster serves
  `monitoring.coreos.com/v1`. Keep that capability check.
- New behaviour gets a default, a render assertion for on and off, and a note in
  [`docs/observability.md`](../observability.md).

## Watchdog

`charts/watchdog` is the only Helm chart for the watchdog. It is off by default.

A healing action changes the cluster only when both gates are open:

1. `rbac.actions.<action>.enabled: true` grants the verb.
2. `actions.dryRun: false`, globally or on the check.

Never enable a healing action by default. New check kinds ship with safe
defaults, a render assertion when they are conditional, and a `CHANGELOG.md`
entry.
