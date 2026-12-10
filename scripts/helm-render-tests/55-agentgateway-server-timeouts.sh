#!/usr/bin/env bash
# Render scenario 55. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

# ---------------------------------------------------------------------------
# agentgateway.config.serverWriteTimeout / providerRequestTimeout: the chart
# ships 300s instead of the binary's 60s, which cuts any response that takes
# longer to write, SSE streams included. "" leaves the key out so the binary
# default applies.
# ---------------------------------------------------------------------------
blue "==> Scenario 55: agentgateway server timeouts"

for mode in hybrid external; do
  out55="$TMP/agentgateway-timeouts-$mode.yaml"
  render_default "$out55" --set global.deploymentMode="$mode"
  cm55="$TMP/agentgateway-timeouts-$mode-cm.yaml"
  document_named "$out55" agentgateway-env-vars "$cm55"
  assert_contains "$cm55" 'SERVER_WRITE_TIMEOUT: "300s"' \
    "agentgateway timeouts ($mode): SERVER_WRITE_TIMEOUT defaults to 300s"
  assert_contains "$cm55" 'PROVIDER_REQUEST_TIMEOUT: "300s"' \
    "agentgateway timeouts ($mode): PROVIDER_REQUEST_TIMEOUT defaults to 300s"
done

out55o="$TMP/agentgateway-timeouts-override.yaml"
render_default "$out55o" \
  --set agentgateway.config.serverWriteTimeout=600s \
  --set agentgateway.config.providerRequestTimeout=""
cm55o="$TMP/agentgateway-timeouts-override-cm.yaml"
document_named "$out55o" agentgateway-env-vars "$cm55o"
assert_contains "$cm55o" 'SERVER_WRITE_TIMEOUT: "600s"' \
  "agentgateway timeouts: serverWriteTimeout is overridable"
assert_not_contains "$cm55o" 'PROVIDER_REQUEST_TIMEOUT' \
  "agentgateway timeouts: an empty providerRequestTimeout keeps the binary default"
