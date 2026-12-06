#!/usr/bin/env bash
# Render scenarios 53, 53b, 53c, 53d. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

# ---------------------------------------------------------------------------
# 53. The ClickStack ingest gateway waits for its OIDC issuer.
#
# The collector's OIDC authenticator fetches the issuer's discovery document
# once, at start, and the collector exits if it cannot. On a fresh saas install
# the gateway can start before DataCore serves it, so the pod waits in an init
# container instead of restarting under CrashLoopBackOff.
# ---------------------------------------------------------------------------
SAAS_ARGS=(
  --set global.deploymentMode=saas
  --set global.domain=cp.example.com
)
GW=clickstack-ingest-gateway
DISCOVERY='http://datacore.default.svc.cluster.local/.well-known/openid-configuration'

init_names() {
  local file="$1"
  ruby -ryaml -e '
    YAML.load_stream(File.read(ARGV.fetch(0), encoding: "UTF-8")) do |d|
      next unless d.is_a?(Hash) && d["kind"] == "Deployment" && d.dig("metadata", "name") == ARGV.fetch(1)
      puts((d.dig("spec", "template", "spec", "initContainers") || []).map { |c| c["name"] }.join(","))
    end
  ' "$file" "$GW"
}

assert_init() {
  local file="$1" expected="$2" msg="$3" actual
  actual="$(init_names "$file")"
  if [[ "$actual" == "$expected" ]]; then
    green "ok  - $msg"
  else
    red "FAIL: $msg"
    red "  $GW initContainers expected: '$expected', actual: '$actual'"
    exit 1
  fi
}

blue "==> Scenario 53: ingest gateway waits for DataCore's OIDC issuer"
out53="$TMP/scenario-53-saas.yaml"
render_default "$out53" "${SAAS_ARGS[@]}"
assert_init "$out53" wait-for-oidc-issuer \
  "saas: the ingest gateway waits for the issuer before the collector starts"
gw53="$TMP/scenario-53-gateway.yaml"
document_named_kind "$out53" Deployment "$GW" "$gw53"
assert_contains "$gw53" "URL=\"${DISCOVERY}\"" \
  "saas: the wait probes the discovery document of the issuer the collector is configured with"
assert_contains "$gw53" '^ +image: ".*/nt-docker/postgres:17\.[0-9]+-alpine"$' \
  "saas: the wait reuses the wait-for-postgresql image"
assert_contains "$gw53" '^ +runAsUser: 65534$' \
  "kubernetes: the wait runs as a non-root UID, as the pod's runAsNonRoot requires"
cfg53="$TMP/scenario-53-config.yaml"
document_named_kind "$out53" ConfigMap "${GW}-config" "$cfg53"
assert_contains "$cfg53" 'issuer_url: "http://datacore\.default\.svc\.cluster\.local"$' \
  "saas: the collector's issuer is the URL the wait derives its probe from"

# 53b. The wait can be turned off.
blue "==> Scenario 53b: auth.waitForIssuer=false renders no wait"
out53b="$TMP/scenario-53b-off.yaml"
render_default "$out53b" "${SAAS_ARGS[@]}" --set "$GW.auth.waitForIssuer=false"
assert_init "$out53b" "" "waitForIssuer=false: no init container"

# 53c. An https issuer is not probed: busybox wget has no CA for it.
blue "==> Scenario 53c: an https issuerUrl renders no wait"
out53c="$TMP/scenario-53c-https.yaml"
render_default "$out53c" "${SAAS_ARGS[@]}" \
  --set "$GW.auth.issuerUrl=https://issuer.example.com" \
  --set datacore.telemetryJwt.issuerUrl=https://issuer.example.com
assert_init "$out53c" "" "https issuer: no init container, the render is unchanged"

# 53d. OpenShift assigns the UID; a fixed one is rejected by restricted-v2.
blue "==> Scenario 53d: OpenShift pins no UID on the wait"
out53d="$TMP/scenario-53d-openshift.yaml"
render_default "$out53d" "${SAAS_ARGS[@]}" \
  --api-versions route.openshift.io/v1 --set global.platform=openshift
assert_init "$out53d" wait-for-oidc-issuer "openshift: the ingest gateway still waits"
gw53d="$TMP/scenario-53d-gateway.yaml"
document_named_kind "$out53d" Deployment "$GW" "$gw53d"
assert_not_contains "$gw53d" '^ +runAsUser: [0-9]+$' \
  "openshift: the wait pins no runAsUser"
