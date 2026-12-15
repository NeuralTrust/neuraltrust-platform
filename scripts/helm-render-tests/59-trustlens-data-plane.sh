#!/usr/bin/env bash
# Render scenario 59: the TrustLens hybrid Data Plane. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

TRUSTLENS_FILE="$TMP/trustlens-on.yaml"
cat > "$TRUSTLENS_FILE" <<'VALUES'
global:
  products:
    trustlens: true
trustlens:
  configSync:
    endpoint: https://trustlens-configsync.example.com
    existingSecret:
      name: trustlens-config-sync
  sensitivePostgres:
    existingSecret:
      name: trustlens-sensitive-pg
  operationalPostgres:
    existingSecret:
      name: trustlens-operational-pg
  worker:
    collector:
      tlsSecretName: trustlens-collector-tls
VALUES

blue "==> Scenario 59: TrustLens is off unless selected"
out59off="$TMP/scenario-trustlens-off.yaml"
render_default "$out59off"
assert_not_contains "$out59off" 'name: trustlens-worker' "trustlens off: no worker"
assert_not_contains "$out59off" 'name: trustlens-sealing-key' "trustlens off: no sealing key Secret"

blue "==> Scenario 59a: trustlens-only hybrid"
out59="$TMP/scenario-trustlens-only.yaml"
render_product_slice "$out59" -f "$TRUSTLENS_FILE"
assert_contains "$out59" 'name: trustlens-worker' "trustlens: worker renders"
assert_contains "$out59" 'name: trustlens-files' "trustlens: files plane renders"
assert_not_contains "$out59" 'name: agentgateway-proxy' "trustlens-only: trustgate absent"
assert_not_contains "$out59" 'ENCRYPTION_KEYSET' "trustlens: the Control Plane keyset never reaches the Data Plane"
assert_env_value "$out59" trustlens-worker worker CONFIG_SYNC_TOKEN 'secretKeyRef:trustlens-config-sync/CONFIG_SYNC_TOKEN' \
  "trustlens: token from the operator's Secret"
assert_env_value "$out59" trustlens-files files SENSIBLE_PG_DSN 'secretKeyRef:trustlens-sensitive-pg/SENSIBLE_PG_DSN' \
  "trustlens: sensitive DSN from the operator's Secret"
assert_env_value "$out59" trustlens-files files GOMEMLIMIT '3GiB' "trustlens: files plane sets GOMEMLIMIT"
assert_contains "$out59" 'DP_SEALING_KEY_SECRET: "trustlens-sealing-key"' "trustlens: pods find the sealing key Secret"
assert_contains "$out59" 'resourceNames: \["trustlens-sealing-key"\]' "trustlens: RBAC limited to the sealing key Secret"
assert_contains "$out59" 'verbs: \["get", "update"\]' "trustlens: get and update only, no create"
assert_resource_count "$out59" PersistentVolumeClaim trustlens-blobs 1 "trustlens: filesystem BlobStore claim"
assert_contains "$out59" 'terminationGracePeriodSeconds: 120' "trustlens: running work drains on shutdown"
assert_not_contains "$out59" 'keda\.sh' "trustlens: no KEDA resources, customer clusters may not have KEDA (see AGENTS.md)"
assert_not_contains "$out59" 'kind: HorizontalPodAutoscaler' "trustlens: fixed replicas, no HPA by default (see AGENTS.md)"

blue "==> Scenario 59b: S3 BlobStore without a claim"
out59s3="$TMP/scenario-trustlens-s3.yaml"
render_product_slice "$out59s3" -f "$TRUSTLENS_FILE" \
  --set trustlens.blobStore.driver=s3 --set trustlens.blobStore.s3.bucket=models
assert_resource_count "$out59s3" PersistentVolumeClaim trustlens-blobs 0 "trustlens s3: no claim"
assert_contains "$out59s3" 'MODELSCAN_BLOBSTORE_BUCKET: "models"' "trustlens s3: bucket set"

blue "==> Scenario 59c: TrustLens guards"
assert_render_fails_with 'trustlens.configSync.endpoint is required' "trustlens: endpoint required" \
  --set global.products.trustlens=true
assert_render_fails_with 'must be an https:// URL' "trustlens: plain http refused" \
  -f "$TRUSTLENS_FILE" --set trustlens.configSync.endpoint=http://cp.example.com
assert_render_fails_with 'needs global.deploymentMode=hybrid' "trustlens: hybrid only" \
  -f "$TRUSTLENS_FILE" --set global.deploymentMode=external

blue "==> Scenario 59d: TrustLens follows the shared Redis TLS"
out59tls="$TMP/scenario-trustlens-redis-tls.yaml"
render_product_slice "$out59tls" -f "$TRUSTLENS_FILE" --set global.redis.tls=true
assert_env_value "$out59tls" trustlens-files files REDIS_TLS_ENABLED 'secretKeyRef:redis-secrets/REDIS_TLS' \
  "trustlens: REDIS_TLS_ENABLED from the shared Redis Secret"

blue "==> Scenario 59e: global pod metadata reaches the TrustLens pods"
out59pm="$TMP/scenario-trustlens-pod-metadata.yaml"
render_product_slice "$out59pm" -f "$TRUSTLENS_FILE" \
  --set global.podLabels.example\\.com/flow=platform --set global.podAnnotations.example\\.com/owner=team
for w in trustlens-worker trustlens-files; do
  got="$(yq eval "select(.kind == \"Deployment\" and .metadata.name == \"$w\") | .spec.template.metadata.labels[\"example.com/flow\"] + \"/\" + .spec.template.metadata.annotations[\"example.com/owner\"]" "$out59pm" | sed '/^$/d;/^---$/d')"
  if [[ "$got" != "platform/team" ]]; then
    red "FAIL: trustlens: $w carries the global pod label and annotation (got: $got)"
    exit 1
  fi
  green "ok  - trustlens: $w carries the global pod label and annotation"
done
