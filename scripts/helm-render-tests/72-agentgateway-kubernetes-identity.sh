#!/usr/bin/env bash
# Render scenario 72. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

# ---------------------------------------------------------------------------
# 72. agentgateway operational telemetry names its Deployment, namespace and pod
# ---------------------------------------------------------------------------
# The planes share service.name=trustgate, so these variables are what tells
# them apart in the in-release collector.
blue "==> Scenario 72: agentgateway Kubernetes identity"

OPS=(--set global.observability.operationalTelemetry=true)

out72="$TMP/scenario-agw-k8s-identity.yaml"
render_default "$out72" --set global.deploymentMode=external "${OPS[@]}"
for plane in agentgateway-admin:admin agentgateway-proxy:proxy agentgateway-mcp:mcp; do
  deployment="${plane%%:*}" container="${plane##*:}"
  assert_env_value "$out72" "$deployment" "$container" K8S_DEPLOYMENT_NAME "$deployment" \
    "$deployment: reports its own Deployment name"
  assert_env_value "$out72" "$deployment" "$container" K8S_NAMESPACE_NAME fieldRef:metadata.namespace \
    "$deployment: namespace comes from the downward API"
  assert_env_value "$out72" "$deployment" "$container" K8S_POD_NAME fieldRef:metadata.name \
    "$deployment: pod name comes from the downward API"
done

# Off by default: an existing install's pods must not restart for it.
out72d="$TMP/scenario-agw-k8s-identity-default.yaml"
render_default "$out72d" --set global.deploymentMode=external
assert_not_contains "$out72d" 'name: K8S_(DEPLOYMENT|NAMESPACE|POD)_NAME' \
  "external default: no Kubernetes identity without operational telemetry"

out72h="$TMP/scenario-agw-k8s-identity-hybrid.yaml"
render_default "$out72h" "${OPS[@]}"
assert_not_contains "$out72h" 'name: K8S_(DEPLOYMENT|NAMESPACE|POD)_NAME' \
  "hybrid: no Kubernetes identity, the egress collector would strip it"

out72e="$TMP/scenario-agw-k8s-identity-extraenv.yaml"
render_default "$out72e" --set global.deploymentMode=external "${OPS[@]}" \
  --set 'agentgateway.dataPlane.extraEnv[0].name=K8S_DEPLOYMENT_NAME' \
  --set 'agentgateway.dataPlane.extraEnv[0].value=custom'
assert_env_value "$out72e" agentgateway-proxy proxy K8S_DEPLOYMENT_NAME custom \
  "agentgateway proxy: K8S_DEPLOYMENT_NAME in extraEnv wins"
assert_occurrences "$out72e" 'name: K8S_DEPLOYMENT_NAME' 3 \
  "agentgateway: K8S_DEPLOYMENT_NAME renders once per plane"
