#!/usr/bin/env bash
# Render scenario 74. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

blue "==> Scenario 74: the OpenTelemetry Collector asks for no volume"

ARGS74=(--set global.observability.enabled=true)
out74="$TMP/collector-no-buffer.yaml"

assert_no_buffer() {
  local file="$1" label="$2" doc="$TMP/collector-deployment.yaml"
  document_named_kind "$file" Deployment otel-collector "$doc"
  assert_contains "$doc" 'mountPath: /etc/otelcol$' "$label: the collector mounts its config"
  assert_not_contains "$doc" 'persistentVolumeClaim|/var/lib/otelcol/buffer' "$label: the collector mounts no claim"
  assert_not_contains "$file" '^  name: otel-collector-buffer$' "$label: no buffer PVC"
}

render_default "$out74" "${ARGS74[@]}"
assert_no_buffer "$out74" "default"

# Values files written for earlier charts keep installing.
render_default "$out74" "${ARGS74[@]}" \
  --set global.observability.collector.bufferPVC.enabled=true \
  --set global.observability.collector.bufferPVC.size=5Gi
assert_no_buffer "$out74" "old bufferPVC values"

render_default "$out74" "${ARGS74[@]}" \
  --set global.observability.collector.autoscaling.enabled=true
assert_no_buffer "$out74" "autoscaling"
document_named_kind "$out74" HorizontalPodAutoscaler otel-collector "$TMP/collector-hpa.yaml"
green "ok  - autoscaling needs no other setting"
