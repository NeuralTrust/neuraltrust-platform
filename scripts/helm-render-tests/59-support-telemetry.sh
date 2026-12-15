#!/usr/bin/env bash
# Render scenario 59. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"

# ---------------------------------------------------------------------------
# 59. global.observability.supportTelemetry: opt-in health metrics to
# NeuralTrust.
#
# external / saas: the watchdog forwards them, with an enrolment token from a
# Secret, to the hosts of the region (it builds those itself, never from
# global.domain). TrustGate's metrics are turned on into the in-release
# collector so the watchdog can read them; its traces stay off. Consent without
# the watchdog, a region or an enrolment fails the render instead of sending
# nothing. hybrid: the same consent as operationalTelemetry. Unset, nothing
# changes.
# ---------------------------------------------------------------------------
blue "==> Scenario 59: support telemetry"
st_values="$TMP/support-telemetry.yaml"
cat > "$st_values" <<'EOF'
global:
  observability:
    supportTelemetry:
      enabled: true
      region: eu
      enrolment:
        existingSecret: neuraltrust-support-telemetry
EOF

# Fail-closed guards (compat suite).
assert_render_fails_with "needs watchdog.enabled=true" \
  "supportTelemetry in external without the watchdog fails" \
  -f "$st_values" --set global.deploymentMode=external --set global.secrets.generator.enabled=false
assert_render_fails_with "region must be eu or us" \
  "supportTelemetry with an unknown region fails" \
  -f "$st_values" --set global.deploymentMode=external --set watchdog.enabled=true \
  --set global.observability.supportTelemetry.region=ap --set global.secrets.generator.enabled=false
assert_render_fails_with "needs an enrolment token" \
  "supportTelemetry without an enrolment fails" \
  -f "$st_values" --set global.deploymentMode=external --set watchdog.enabled=true \
  --set global.observability.supportTelemetry.enrolment.existingSecret= --set global.secrets.generator.enabled=false

suite_full || exit 0

wd_config="$TMP/scenario-59-wd-config.yaml"

# saas, operator Secret, network policies on.
out59s="$TMP/scenario-59-saas.yaml"
render_default "$out59s" -f "$st_values" --set global.deploymentMode=saas \
  --set watchdog.enabled=true --set watchdog.networkPolicy.enabled=true
document_named_kind "$out59s" ConfigMap neuraltrust-watchdog-config "$wd_config"
assert_contains "$wd_config" '^    supportTelemetry:$' "saas: watchdog config has supportTelemetry"
assert_contains "$wd_config" '^      region: "eu"$' "saas: region from values"
assert_contains "$wd_config" '^      deploymentMode: "saas"$' "saas: deploymentMode stamped"
assert_contains "$wd_config" '^      enrolmentTokenEnv: ENROLMENT_TOKEN$' "saas: token read from ENROLMENT_TOKEN"
assert_not_contains "$wd_config" 'dataBridgeAddress|caFile|^      endpoint:' \
  "saas: no host override, no CA without global.customCaCert"
assert_env_value "$out59s" neuraltrust-watchdog watchdog ENROLMENT_TOKEN \
  "secretKeyRef:neuraltrust-support-telemetry/ENROLMENT_TOKEN" \
  "saas: watchdog reads the operator's enrolment Secret"
assert_not_contains "$out59s" 'name: neuraltrust-watchdog-support-telemetry$' \
  "saas: no chart Secret when existingSecret is set"
np="$TMP/scenario-59-np.yaml"
document_named_kind "$out59s" NetworkPolicy neuraltrust-watchdog "$np"
assert_contains "$np" 'cidr: 0.0.0.0/0' "saas: NetworkPolicy allows egress to the NeuralTrust hosts"
assert_contains "$np" 'port: 443' "saas: on TCP 443"
gw_env="$TMP/scenario-59-gw-env.yaml"
document_named_kind "$out59s" ConfigMap agentgateway-env-vars "$gw_env"
assert_contains "$gw_env" 'OPS_METRICS_ENABLED: "true"' "saas: TrustGate metrics on"
assert_contains "$gw_env" 'OTEL_EXPORTER_OTLP_METRICS_ENDPOINT: "http://clickstack-collector[.]default[.]svc[.]cluster[.]local:4318/v1/metrics"' \
  "saas: TrustGate metrics go to the in-release collector"
assert_not_contains "$gw_env" 'OPS_TRACES_ENABLED' "saas: TrustGate traces stay off"

# external, token in values, custom CA, operationalTelemetry also on.
out59e="$TMP/scenario-59-external.yaml"
render_default "$out59e" -f "$st_values" --set global.deploymentMode=external --set watchdog.enabled=true \
  --set global.observability.supportTelemetry.enrolment.existingSecret= \
  --set global.observability.supportTelemetry.enrolment.token=example-enrolment-token \
  --set global.customCaCert.enabled=true --set global.customCaCert.secretName=corp-ca \
  --set global.observability.operationalTelemetry=true
document_named_kind "$out59e" ConfigMap neuraltrust-watchdog-config "$wd_config"
assert_contains "$wd_config" '^      deploymentMode: "external"$' "external: deploymentMode stamped"
assert_contains "$wd_config" '^      caFile: "/etc/ssl/certs/custom-ca[.]crt"$' "external: the custom CA is trusted"
assert_env_value "$out59e" neuraltrust-watchdog watchdog ENROLMENT_TOKEN \
  "secretKeyRef:neuraltrust-watchdog-support-telemetry/ENROLMENT_TOKEN" \
  "external: watchdog reads the chart's enrolment Secret"
assert_secret_key "$out59e" neuraltrust-watchdog-support-telemetry present ENROLMENT_TOKEN \
  "external: the chart renders the enrolment Secret from enrolment.token"
document_named_kind "$out59e" ConfigMap agentgateway-env-vars "$gw_env"
assert_occurrences "$gw_env" '^  OPS_METRICS_ENABLED:' 1 \
  "external: one OPS_METRICS_ENABLED with operationalTelemetry also on"

# hybrid: the same render as operationalTelemetry, and no watchdog forwarder.
out59h="$TMP/scenario-59-hybrid.yaml"
out59o="$TMP/scenario-59-hybrid-ops.yaml"
render_default "$out59h" --set watchdog.enabled=true --set global.observability.supportTelemetry.enabled=true
render_default "$out59o" --set watchdog.enabled=true --set global.observability.operationalTelemetry=true
egress_h="$TMP/scenario-59-egress-h.yaml"
egress_o="$TMP/scenario-59-egress-o.yaml"
document_named_kind "$out59h" ConfigMap clickstack-egress-collector-config "$egress_h"
document_named_kind "$out59o" ConfigMap clickstack-egress-collector-config "$egress_o"
if ! diff -q "$egress_h" "$egress_o" >/dev/null; then
  red "FAIL: hybrid: supportTelemetry renders the egress collector like operationalTelemetry"
  diff "$egress_h" "$egress_o" | head -20
  exit 1
fi
green "ok  - hybrid: supportTelemetry renders the egress collector like operationalTelemetry"
document_named_kind "$out59h" ConfigMap neuraltrust-watchdog-config "$wd_config"
assert_not_contains "$wd_config" 'supportTelemetry:' "hybrid: no watchdog forwarder"

# Unset: no forwarder, no token env, no TrustGate metrics in external.
out59u="$TMP/scenario-59-unset.yaml"
render_default "$out59u" --set global.deploymentMode=external --set watchdog.enabled=true
document_named_kind "$out59u" ConfigMap neuraltrust-watchdog-config "$wd_config"
assert_not_contains "$wd_config" 'supportTelemetry:' "unset: no watchdog forwarder"
assert_env_value "$out59u" neuraltrust-watchdog watchdog ENROLMENT_TOKEN ABSENT "unset: no enrolment token env"
document_named_kind "$out59u" ConfigMap agentgateway-env-vars "$gw_env"
assert_not_contains "$gw_env" 'OPS_METRICS_ENABLED' "unset: TrustGate metrics stay off"
