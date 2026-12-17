#!/usr/bin/env bash
# Render scenario 62. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"

# ---------------------------------------------------------------------------
# 62. agentgateway proxy GOMEMLIMIT follows its memory limit
# ---------------------------------------------------------------------------
# The proxy accepts request bodies up to 128 MiB, so the Go runtime needs a soft
# limit below the pod's, or a burst of large bodies is OOM-killed before the GC
# runs. The chart sets it to 75% of limits.memory.
blue "==> Scenario 62: agentgateway proxy GOMEMLIMIT"

out62="$TMP/scenario-agw-gomemlimit-default.yaml"
render_default "$out62"
assert_env_value "$out62" agentgateway-proxy proxy GOMEMLIMIT 1536MiB \
  "agentgateway proxy: GOMEMLIMIT is 75% of the default 2Gi limit"
assert_env_value "$out62" agentgateway-mcp mcp GOMEMLIMIT ABSENT \
  "agentgateway mcp: no GOMEMLIMIT (its listener keeps 8 MiB bodies)"

out62m="$TMP/scenario-agw-gomemlimit-mi.yaml"
render_default "$out62m" --set agentgateway.dataPlane.resources.limits.memory=4096Mi
assert_env_value "$out62m" agentgateway-proxy proxy GOMEMLIMIT 3072MiB \
  "agentgateway proxy: GOMEMLIMIT follows a limit given in Mi"

out62g="$TMP/scenario-agw-gomemlimit-g.yaml"
render_default "$out62g" --set agentgateway.dataPlane.resources.limits.memory=3G
assert_env_value "$out62g" agentgateway-proxy proxy GOMEMLIMIT 2145MiB \
  "agentgateway proxy: GOMEMLIMIT follows a limit given in G"

out62o="$TMP/scenario-agw-gomemlimit-override.yaml"
render_default "$out62o" \
  --set 'agentgateway.dataPlane.extraEnv[0].name=GOMEMLIMIT' \
  --set 'agentgateway.dataPlane.extraEnv[0].value=900MiB'
assert_env_value "$out62o" agentgateway-proxy proxy GOMEMLIMIT 900MiB \
  "agentgateway proxy: GOMEMLIMIT in extraEnv wins"
assert_occurrences "$out62o" 'name: GOMEMLIMIT' 1 \
  "agentgateway proxy: GOMEMLIMIT in extraEnv is not rendered twice"

out62n="$TMP/scenario-agw-gomemlimit-nolimit.yaml"
render_default "$out62n" --set agentgateway.dataPlane.resources.limits=null
assert_env_value "$out62n" agentgateway-proxy proxy GOMEMLIMIT ABSENT \
  "agentgateway proxy: no memory limit, no GOMEMLIMIT"
