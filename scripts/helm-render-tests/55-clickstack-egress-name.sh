#!/usr/bin/env bash
# Render scenario 55. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

# ---------------------------------------------------------------------------
# 55. The hybrid egress Service name follows global.clickstack.egress.
#
# values.yaml documents fullnameOverride; nameOverride, which it documented
# before and no template read, is accepted as a fallback. Every consumer
# resolves the name through one helper, so the Service, its -config ConfigMap
# and every OTLP endpoint move together. Unset, the name stays
# clickstack-egress-collector (01-hybrid-minimal fences the default render).
# ---------------------------------------------------------------------------
blue "==> Scenario 55: hybrid egress Service name override"

assert_egress_name() {
  local out="$1" name="$2" label="$3"
  assert_occurrences "$out" "^  name: ${name}$" 1 \
    "${label}: one egress Service named ${name}"
  assert_contains "$out" "^  name: ${name}-config$" \
    "${label}: egress ConfigMap is ${name}-config"
  assert_contains "$out" "^ {6,}name: ${name}-config$" \
    "${label}: DataAgent mounts ${name}-config"
  assert_contains "$out" "http://${name}\.default\.svc\.cluster\.local:4318/v1/logs" \
    "${label}: product OTLP endpoint points at ${name}"
  assert_env_value "$out" neuraltrust-watchdog watchdog OTEL_EXPORTER_OTLP_ENDPOINT \
    "http://${name}.default.svc.cluster.local:4318" \
    "${label}: watchdog OTLP endpoint points at ${name}"
  # The component label and the sidecar's container name keep the default on
  # purpose; only the Service, the ConfigMap and the addresses move.
  assert_not_contains "$out" '^  name: clickstack-egress-collector(-config)?$' \
    "${label}: no Service or ConfigMap keeps the default name"
  assert_not_contains "$out" 'clickstack-egress-collector\.default\.svc' \
    "${label}: no endpoint still points at clickstack-egress-collector"
}

WATCHDOG_ON=(--set global.observability.enabled=true
  --set global.observability.hostedExport.enabled=false
  --set watchdog.enabled=true)

out55a="$TMP/scenario-55-fullname.yaml"
render_default "$out55a" "${WATCHDOG_ON[@]}" \
  --set global.clickstack.egress.fullnameOverride=otel-egress
assert_egress_name "$out55a" otel-egress "fullnameOverride"

out55b="$TMP/scenario-55-name.yaml"
render_default "$out55b" "${WATCHDOG_ON[@]}" \
  --set global.clickstack.egress.nameOverride=otel-egress
assert_egress_name "$out55b" otel-egress "nameOverride fallback"

out55c="$TMP/scenario-55-both.yaml"
render_default "$out55c" "${WATCHDOG_ON[@]}" \
  --set global.clickstack.egress.fullnameOverride=otel-egress \
  --set global.clickstack.egress.nameOverride=ignored-egress
assert_egress_name "$out55c" otel-egress "both set"
assert_not_contains "$out55c" 'ignored-egress' \
  "both set: fullnameOverride wins over nameOverride"

# Operational telemetry uses host:port (the SDK appends the signal path).
out55d="$TMP/scenario-55-operational.yaml"
render_default "$out55d" --set global.observability.operationalTelemetry=true \
  --set global.clickstack.egress.fullnameOverride=otel-egress
assert_contains "$out55d" 'OPENTELEMETRY_TRACES_ENDPOINT: "otel-egress\.default\.svc\.cluster\.local:4318"' \
  "operational telemetry: TrustGuard traces follow the override"
assert_contains "$out55d" 'OTEL_EXPORTER_OTLP_TRACES_ENDPOINT: "http://otel-egress\.default\.svc\.cluster\.local:4318/v1/traces"' \
  "operational telemetry: AgentGateway traces follow the override"

# global.proxy: NO_PROXY carries the overridden name, so the in-cluster hop
# does not go through the corporate proxy.
out55e="$TMP/scenario-55-proxy.yaml"
render_default "$out55e" --set global.proxy.enabled=true \
  --set global.proxy.httpProxy=http://proxy.corp.example:3128 \
  --set global.proxy.httpsProxy=http://proxy.corp.example:3128 \
  --set global.clickstack.egress.fullnameOverride=otel-egress
assert_contains "$out55e" 'otel-collector,otel-egress' \
  "global.proxy: NO_PROXY lists the overridden egress Service"
assert_not_contains "$out55e" 'otel-collector,clickstack-egress-collector' \
  "global.proxy: NO_PROXY no longer lists the default name"
