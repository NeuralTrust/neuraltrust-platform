#!/usr/bin/env bash
# Render scenario 52. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

# ---------------------------------------------------------------------------
# 52. data-plane-api.dataPlane.components.api.egress reaches the API.
#
# TrustTest only calls public addresses unless the operator opens chosen
# private ranges. The settings are values of their own, so an install no longer
# needs extraEnv, and the API copies them into the evaluation Jobs itself.
# ---------------------------------------------------------------------------
EGRESS=data-plane-api.dataPlane.components.api.egress

blue "==> Scenario 52: data-plane-api egress settings"
out52d="$TMP/scenario-52-egress-default.yaml"
render_default "$out52d" --set data-plane-api.dataPlane.components.api.k8sJobs.enabled=true
assert_env_value "$out52d" data-plane-api api EGRESS_ALLOWED_NETWORKS ABSENT \
  "default: no allowed networks render"
assert_env_value "$out52d" data-plane-api api EGRESS_ALLOW_PRIVATE_NETWORKS ABSENT \
  "default: private networks stay closed"

out52="$TMP/scenario-52-egress.yaml"
render_default "$out52" \
  --set "$EGRESS.allowedNetworks={10.20.0.0/16,fd12:3456::/48}" \
  --set "$EGRESS.allowPrivateNetworks=true"
assert_env_value "$out52" data-plane-api api EGRESS_ALLOWED_NETWORKS "10.20.0.0/16,fd12:3456::/48" \
  "allowedNetworks render as one comma-separated variable"
assert_env_value "$out52" data-plane-api api EGRESS_ALLOW_PRIVATE_NETWORKS true \
  "allowPrivateNetworks renders"

out52x="$TMP/scenario-52-egress-extra-env.yaml"
render_default "$out52x" \
  --set "$EGRESS.allowPrivateNetworks=true" \
  --set "data-plane-api.dataPlane.components.api.extraEnv[0].name=EGRESS_ALLOW_PRIVATE_NETWORKS" \
  --set-string "data-plane-api.dataPlane.components.api.extraEnv[0].value=true"
assert_env_value "$out52x" data-plane-api api EGRESS_ALLOW_PRIVATE_NETWORKS true \
  "an existing extraEnv workaround keeps working"
api_count="$(ruby -ryaml -e '
  YAML.load_stream(File.read(ARGV.fetch(0))) do |d|
    next unless d.is_a?(Hash) && d["kind"] == "Deployment" && d.dig("metadata", "name") == "data-plane-api"
    api = d.dig("spec", "template", "spec", "containers").find { |c| c["name"] == "api" }
    puts (api["env"] || []).count { |e| e["name"] == "EGRESS_ALLOW_PRIVATE_NETWORKS" }
  end' "$out52x")"
if [[ "$api_count" != 1 ]]; then
  red "FAIL: EGRESS_ALLOW_PRIVATE_NETWORKS renders twice next to extraEnv; helm upgrade would refuse it"
  exit 1
fi
green "ok  - extraEnv and the value render the variable once"

assert_render_fails_with "is not a CIDR" "a malformed allowedNetworks entry fails the render" \
  --set "$EGRESS.allowedNetworks={corp.example.com}"
assert_render_fails_with "must be a list of CIDRs" "a string allowedNetworks fails the render" \
  --set-string "$EGRESS.allowedNetworks=10.20.0.0/16"
