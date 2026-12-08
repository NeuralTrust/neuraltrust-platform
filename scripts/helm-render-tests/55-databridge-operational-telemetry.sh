#!/usr/bin/env bash
# Run through scripts/test-helm-render.sh.
source "$(dirname "$0")/lib.sh"
suite_full || exit 0

blue "==> Scenario 55: DataBridge metrics follow global.observability.operationalTelemetry"

# DataBridge renders only in saas mode. Its own metrics are operational
# telemetry: off unless the operator opts in, and then sent where the other
# control-plane services send theirs.
SAAS=(--set global.deploymentMode=saas --set global.domain=cp.example.com)
COLLECTOR="http://clickstack-collector.default.svc.cluster.local:4318"

# --- default: nothing new renders -------------------------------------------
out="$TMP/databridge-ot-default.yaml"
cm="$TMP/databridge-ot-default-cm.yaml"
render_default "$out" "${SAAS[@]}"
document_named_kind "$out" ConfigMap databridge-config "$cm"
assert_not_contains "$cm" 'OTEL_METRICS_ENABLED' \
  "databridge default: no OTEL_METRICS_ENABLED (operational telemetry is opt-in)"
assert_not_contains "$cm" 'OTEL_EXPORTER_OTLP_ENDPOINT' \
  "databridge default: no OTLP endpoint"
assert_env_value "$out" databridge databridge OTEL_EXPORTER_OTLP_HEADERS ABSENT \
  "databridge default: no collector token mounted"

# --- opted in: the in-release collector, with its token ----------------------
out_on="$TMP/databridge-ot-on.yaml"
cm_on="$TMP/databridge-ot-on-cm.yaml"
render_default "$out_on" "${SAAS[@]}" --set global.observability.operationalTelemetry=true
document_named_kind "$out_on" ConfigMap databridge-config "$cm_on"
assert_contains "$cm_on" '^  OTEL_METRICS_ENABLED: "true"$' \
  "databridge opt-in: OTEL_METRICS_ENABLED is true"
assert_contains "$cm_on" "^  OTEL_EXPORTER_OTLP_ENDPOINT: \"${COLLECTOR}\"\$" \
  "databridge opt-in: base endpoint is the in-release collector (the SDK appends /v1/metrics)"
assert_env_value "$out_on" databridge databridge OTEL_EXPORTER_OTLP_HEADERS \
  "secretKeyRef:clickstack-collector-secrets/OTEL_EXPORTER_OTLP_HEADERS" \
  "databridge opt-in: collector token comes from clickstack-collector-secrets"

# The ConfigMap checksum is what rolls the pods on a toggle.
sum_off=$(yq -N 'select(.kind == "Deployment" and .metadata.name == "databridge")
  | .spec.template.metadata.annotations["checksum/config"]' "$out")
sum_on=$(yq -N 'select(.kind == "Deployment" and .metadata.name == "databridge")
  | .spec.template.metadata.annotations["checksum/config"]' "$out_on")
if [[ -z "$sum_off" || "$sum_off" == "$sum_on" ]]; then
  red "FAIL: databridge: checksum/config must change when operational telemetry is toggled"
  exit 1
fi
green "ok  - databridge: toggling operational telemetry rolls the pods"

# --- explicit collector: used as is, and our token stays out of it ----------
out_ex="$TMP/databridge-ot-explicit.yaml"
cm_ex="$TMP/databridge-ot-explicit-cm.yaml"
render_default "$out_ex" "${SAAS[@]}" --set global.observability.operationalTelemetry=true \
  --set global.observability.collector.endpoint=http://otel.example.com:4318
document_named_kind "$out_ex" ConfigMap databridge-config "$cm_ex"
assert_contains "$cm_ex" '^  OTEL_EXPORTER_OTLP_ENDPOINT: "http://otel.example.com:4318"$' \
  "databridge opt-in: global.observability.collector.endpoint wins"
assert_env_value "$out_ex" databridge databridge OTEL_EXPORTER_OTLP_HEADERS ABSENT \
  "databridge opt-in: an explicit collector does not get the in-release token"

# --- opted in but no destination: render nothing rather than export to localhost
out_nd="$TMP/databridge-ot-nodest.yaml"
cm_nd="$TMP/databridge-ot-nodest-cm.yaml"
render_default "$out_nd" "${SAAS[@]}" --set global.observability.operationalTelemetry=true \
  --set global.observability.collector.autoDiscover=false
document_named_kind "$out_nd" ConfigMap databridge-config "$cm_nd"
assert_not_contains "$cm_nd" 'OTEL_METRICS_ENABLED' \
  "databridge opt-in, autoDiscover=false, no endpoint: metrics stay off"
assert_env_value "$out_nd" databridge databridge OTEL_EXPORTER_OTLP_HEADERS ABSENT \
  "databridge opt-in, no destination: no collector token mounted"
