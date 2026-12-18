#!/usr/bin/env bash
# Render scenario 63. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"

# ---------------------------------------------------------------------------
# 63. Hybrid planes emit usage records.
#
# NeuralTrust meters a hybrid plane only from its usage.1.record logs, and both
# binaries default USAGE_RECORDS_ENABLED to false. Without the key a hybrid
# customer's billing reads zero while its request metadata still arrives.
# External (on-prem) installs are not billed and are left untouched.
# Dedicated is fenced in 36-dedicated.
# ---------------------------------------------------------------------------
blue "==> Scenario 63: hybrid usage records"

assert_usage_records() {
  local out="$1" want="$2" label="$3" cm doc
  for cm in agentgateway-env-vars trustguard-env-vars; do
    doc="$TMP/63-${label// /-}-${cm}.yaml"
    document_named_kind "$out" ConfigMap "$cm" "$doc"
    if [[ "$want" == present ]]; then
      assert_contains "$doc" 'USAGE_RECORDS_ENABLED: "true"' \
        "${label}: ${cm} enables usage records"
    else
      assert_not_contains "$doc" 'USAGE_RECORDS_ENABLED' \
        "${label}: ${cm} leaves usage records unset"
    fi
  done
}

out63="$TMP/scenario-hybrid-usage-records.yaml"
render_default "$out63"
assert_usage_records "$out63" present "hybrid"

out63_ext="$TMP/scenario-external-usage-records.yaml"
render_default "$out63_ext" --set global.deploymentMode=external
assert_usage_records "$out63_ext" absent "external"
