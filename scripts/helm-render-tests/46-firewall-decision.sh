#!/usr/bin/env bash
# Run through scripts/test-helm-render.sh.
source "$(dirname "$0")/lib.sh"
suite_full || exit 0

blue "==> Scenario 46: gateway decision backends and detector double checks"
FW_ARGS=(--set global.firewall.deploy=true)
DECISION_ARGS=("${FW_ARGS[@]}" --set firewall.firewall.gateway.decision.enabled=true)
KEY_ARGS=(--set firewall.firewall.gateway.decision.apiKeyExistingSecret.name=decision-key)

out="$TMP/default.yaml"
render_default "$out" "${FW_ARGS[@]}"
assert_not_contains "$out" DECISION_SERVICE_ "decision backend adds no env by default"
assert_not_contains "$out" 'decision-model-worker|DECISION_MODEL_WORKER_URL' "no decision worker by default"

WORKER_ARGS=(--set firewall.firewall.workers.decision-model.enabled=true)
LOCAL_ARGS=("${DECISION_ARGS[@]}" "${WORKER_ARGS[@]}" --set firewall.firewall.gateway.decision.provider=neuraltrust)

# The worker can be rolled out before changing the gateway provider.
out="$TMP/staged.yaml"
render_default "$out" "${FW_ARGS[@]}" "${WORKER_ARGS[@]}" --set global.imageRegistry=mirror.example.test
assert_not_contains "$out" DECISION_SERVICE_ "staging the worker leaves gateway decisions off"
document_named_kind "$out" Deployment decision-model-worker "$TMP/worker.yaml"
document_named_kind "$out" Service decision-model-worker "$TMP/service.yaml"
fw_tag="$(ruby -ryaml -e 'puts YAML.load_file(ARGV[0]).fetch("appVersion")' "$CHART_DIR/charts/firewall/Chart.yaml")"
assert_contains "$TMP/worker.yaml" "mirror.example.test/firewall-decision-model:$fw_tag" "dedicated image follows global registry and Firewall version"
assert_contains "$TMP/worker.yaml" 'src.workers.decision_model.app:app' "decision worker module"
assert_occurrences "$TMP/worker.yaml" 'nvidia.com/gpu: "1"' 2 "one GPU requested and limited"
assert_contains "$TMP/worker.yaml" 'runAsNonRoot: true' "decision worker uses the non-root image user"
assert_contains "$TMP/worker.yaml" 'failureThreshold: 60' "startup probe allows time for model loading"
assert_contains "$TMP/service.yaml" 'port: 80$' "decision service exposes port 80"
assert_contains "$out" 'DECISION_MODEL_WORKER_URL: "http://decision-model-worker:80"' "gateway can resolve the worker"

out="$TMP/local.yaml"
render_default "$out" -f "$CHART_DIR/values-firewall-decision.yaml.example" \
  --set firewall.firewall.serviceAccount.create=false \
  --set firewall.firewall.serviceAccount.name=existing-firewall \
  --set firewall.firewall.workerDefaults.hostIPC=true \
  --set firewall.firewall.workerDefaults.deploymentStrategy=RollingUpdate \
  --set firewall.firewall.workerDefaults.image.repository=mirror.example.test/firewall-gpu \
  --set firewall.firewall.workerDefaults.image.tag=test-tag \
  --set 'firewall.firewall.workers.decision-model.extraEnv[0].name=TRUSTRT_NUM_STREAMS' \
  --set-string 'firewall.firewall.workers.decision-model.extraEnv[0].value=2'
document_named_kind "$out" Deployment firewall "$TMP/gateway.yaml"
assert_contains "$TMP/gateway.yaml" 'serviceAccountName: existing-firewall' "gateway selects the pre-created identity ServiceAccount"
assert_contains "$TMP/gateway.yaml" 'name: firewall-config' "gateway reads the worker URL from firewall-config"
for pair in PROVIDER=neuraltrust MODEL=nt-decision-1 DOUBLE_CHECK=true TIMEOUT_S=8 API_KEY=ABSENT AUTH=ABSENT URL=ABSENT; do
  assert_env_value "$out" firewall gateway "DECISION_SERVICE_${pair%%=*}" "${pair#*=}" "local decision setting $pair"
done
document_named_kind "$out" Deployment decision-model-worker "$TMP/worker.yaml"
assert_contains "$TMP/worker.yaml" 'firewall-decision-model:test-tag' "worker inherits the release tag only"
assert_not_contains "$TMP/worker.yaml" 'hostIPC: true|DECISION_SERVICE_' "no shared IPC or gateway settings on the decision worker"
assert_contains "$TMP/worker.yaml" 'type: Recreate' "decision worker releases the GPU before replacement"
assert_occurrences "$TMP/worker.yaml" 'name: TRUSTRT_NUM_STREAMS' 1 "no duplicate runtime overrides"
for pair in FIREWALL_DEVICE=cuda:0 TRUSTRT_DTYPE=fp8 TRUSTRT_NUM_STREAMS=2 CUDA_MPS_ACTIVE_THREAD_PERCENTAGE=100 \
    CUDA_MPS_PINNED_DEVICE_MEM_LIMIT=22000M HF_HOME=/tmp/huggingface TRITON_CACHE_DIR=/tmp/triton; do
  assert_env_value "$out" decision-model-worker worker "${pair%%=*}" "${pair#*=}" "decision worker runtime $pair"
done
ruby -ryaml -e '
  refs = ARGV.map do |path|
    container = YAML.load_file(path).dig("spec", "template", "spec", "containers", 0)
    container["env"].find { |e| e["name"] == "JWT_SECRET" }.dig("valueFrom", "secretKeyRef")
  end
  abort "gateway and worker must share JWT_SECRET" unless refs.first && refs.uniq.size == 1
' "$TMP/gateway.yaml" "$TMP/worker.yaml"
green "ok  - gateway and decision worker share the internal JWT Secret"
assert_env_value "$out" toxicity-worker worker TRUSTRT_DTYPE ABSENT "decision runtime settings stay off other workers"

out="$TMP/decision.yaml"
render_default "$out" "${DECISION_ARGS[@]}" "${KEY_ARGS[@]}" \
  --set firewall.firewall.gateway.decision.provider=liquid \
  --set firewall.firewall.gateway.decision.model=d1-ultra \
  --set firewall.firewall.gateway.decision.doubleCheck=true \
  --set firewall.firewall.gateway.decision.url=https://decision.example.test/systemone \
  --set firewall.firewall.gateway.decision.apiKeyExistingSecret.key=token \
  --set firewall.firewall.gateway.decision.timeoutSeconds=20 \
  --set firewall.firewall.gateway.decision.maxRetries=0 \
  --set firewall.firewall.gateway.decision.retryBackoffSeconds=0 \
  --set firewall.firewall.gateway.decision.healthCacheSeconds=0 \
  --set firewall.firewall.gateway.decision.doubleCheckTimeoutSeconds=8
for pair in PROVIDER=liquid MODEL=d1-ultra DOUBLE_CHECK=true AUTH=api_key \
    URL=https://decision.example.test/systemone TIMEOUT_S=20 MAX_RETRIES=0 \
    RETRY_BACKOFF_S=0 HEALTH_CACHE_S=0 DOUBLE_CHECK_TIMEOUT_S=8 API_KEY=secretKeyRef:decision-key/token; do
  assert_env_value "$out" firewall gateway "DECISION_SERVICE_${pair%%=*}" "${pair#*=}" \
    "gateway decision setting $pair"
done
ruby -ryaml -e '
  docs = YAML.load_stream(File.read(ARGV[0])).compact
  docs.each do |d|
    if %w[Secret ConfigMap].include?(d["kind"])
      abort "decision env leaked into #{d["kind"]}" if ((d["data"] || {}).keys + (d["stringData"] || {}).keys).any? { |k| k.start_with?("DECISION_SERVICE_") }
    end
    next unless d["kind"] == "Deployment"
    d.dig("spec", "template", "spec", "containers").each do |c|
      env = c.fetch("env", []).map { |e| e["name"] }
      abort "duplicate env" unless env.uniq == env
      next if d.dig("metadata", "name") == "firewall"
      abort "decision env leaked to #{d.dig("metadata", "name")}" if env.any? { |k| k.start_with?("DECISION_SERVICE_") }
    end
  end
' "$out"
green "ok  - decision credentials and settings reach only the gateway, with no duplicate env"

# Hosted decision models use a Secret unless Microsoft Entra ID is selected.
for provider in typesafe cloudflare openai microsoft google; do
  out="$TMP/$provider.yaml"
  args=("${DECISION_ARGS[@]}" "${KEY_ARGS[@]}" --set "firewall.firewall.gateway.decision.provider=$provider")
  case "$provider" in
    cloudflare) args+=(--set firewall.firewall.gateway.decision.cloudflareAccountId=account-123) ;;
    microsoft) args+=(--set firewall.firewall.gateway.decision.microsoftEntraScope=https://ai.azure.com/.default) ;;
  esac
  render_default "$out" "${args[@]}"
  assert_env_value "$out" firewall gateway DECISION_SERVICE_PROVIDER "$provider" "$provider provider renders"
  assert_env_value "$out" firewall gateway DECISION_SERVICE_DOUBLE_CHECK false "$provider can serve decision routes without double checking"
  assert_env_value "$out" firewall gateway DECISION_SERVICE_API_KEY secretKeyRef:decision-key/DECISION_SERVICE_API_KEY \
    "$provider uses the default Secret key"
  assert_env_value "$out" firewall gateway DECISION_SERVICE_MICROSOFT_ENTRA_SCOPE ABSENT \
    "$provider API-key auth omits the Entra scope"
done
assert_env_value "$TMP/cloudflare.yaml" firewall gateway DECISION_SERVICE_CLOUDFLARE_ACCOUNT_ID account-123 \
  "Cloudflare receives the account ID"

# Entra identity must work even when Redis uses password authentication.
out="$TMP/entra.yaml"
render_default "$out" "${DECISION_ARGS[@]}" \
  --set firewall.firewall.gateway.decision.provider=microsoft \
  --set firewall.firewall.gateway.decision.auth=entra \
  --set firewall.firewall.gateway.decision.model=deployment \
  --set firewall.firewall.gateway.decision.url=https://foundry.example.test \
  --set global.azureIdentity.method=service-principal \
  --set global.azureIdentity.clientId=client --set global.azureIdentity.tenantId=tenant \
  --set global.azureIdentity.clientSecret.name=azure-credential
assert_env_value "$out" firewall gateway AZURE_CLIENT_ID client "decision Entra auth receives the client ID"
assert_env_value "$out" firewall gateway AZURE_CLIENT_SECRET secretKeyRef:azure-credential/AZURE_CLIENT_SECRET \
  "decision Entra auth receives the client Secret reference"
assert_not_contains "$out" 'DECISION_SERVICE_(ENTRA_SCOPE|PROJECT|LOCATION)' "no LLM-only settings"
assert_env_value "$out" firewall gateway DECISION_SERVICE_API_KEY ABSENT "Entra auth has no API-key reference"
assert_env_value "$out" firewall gateway DECISION_SERVICE_MICROSOFT_ENTRA_SCOPE ABSENT \
  "an empty scope keeps the Firewall default"

out="$TMP/aks.yaml"
render_default "$out" "${DECISION_ARGS[@]}" \
  --set firewall.firewall.gateway.decision.provider=microsoft \
  --set firewall.firewall.gateway.decision.auth=entra \
  --set firewall.firewall.gateway.decision.microsoftEntraScope=https://ai.azure.com/.default \
  --set global.azureIdentity.method=workload-identity \
  --set global.azureIdentity.clientId=client --set global.azureIdentity.applyGlobally=true
assert_env_value "$out" firewall gateway DECISION_SERVICE_MICROSOFT_ENTRA_SCOPE https://ai.azure.com/.default \
  "Microsoft Entra auth accepts a custom token scope"
assert_occurrences "$out" DECISION_SERVICE_MICROSOFT_ENTRA_SCOPE 1 "only the gateway receives the Entra scope"
document_named_kind "$out" Deployment firewall "$TMP/gateway.yaml"
assert_contains "$TMP/gateway.yaml" 'azure.workload.identity/use: "true"' "decision Entra auth activates the AKS webhook"
document_named_kind "$out" ServiceAccount firewall "$TMP/sa.yaml"
assert_contains "$TMP/sa.yaml" 'azure.workload.identity/client-id: client' "Firewall ServiceAccount receives the Azure identity"

blue "==> Scenario 46b: invalid decision configuration fails at render time"
assert_render_fails_with 'doubleCheck=true requires decision.enabled=true' "double check needs an enabled backend" \
  "${FW_ARGS[@]}" --set firewall.firewall.gateway.decision.doubleCheck=true
assert_render_fails_with 'apiKeyExistingSecret.name is required' "API-key auth needs a Secret" "${DECISION_ARGS[@]}"
assert_render_fails_with 'provider must be one of' "unknown providers fail" "${DECISION_ARGS[@]}" \
  --set firewall.firewall.gateway.decision.provider=unknown
assert_render_fails_with 'auth must be api_key or entra' "unknown auth fails" "${DECISION_ARGS[@]}" \
  --set firewall.firewall.gateway.decision.auth=unknown
assert_render_fails_with 'auth=entra requires provider=microsoft' "Entra needs an Azure backend" \
  "${DECISION_ARGS[@]}" --set firewall.firewall.gateway.decision.auth=entra
for provider in azure_foundry vertex gemini openai_chat anthropic; do
  assert_render_fails_with "provider=$provider was removed in Firewall v3.0.0" "removed LLM provider $provider fails" \
    "${DECISION_ARGS[@]}" "${KEY_ARGS[@]}" --set "firewall.firewall.gateway.decision.provider=$provider"
done
# The gateway reads the same variable from extraEnv, and exits on a removed value.
ENV_PROVIDER=(--set 'firewall.firewall.gateway.extraEnv[0].name=DECISION_SERVICE_PROVIDER'
  --set 'firewall.firewall.gateway.extraEnv[0].value=azure_foundry')
assert_render_fails_with 'DECISION_SERVICE_PROVIDER=azure_foundry was removed' "removed provider in gateway.extraEnv fails" \
  "${FW_ARGS[@]}" "${ENV_PROVIDER[@]}"
assert_render_fails_with 'DECISION_SERVICE_PROVIDER=vertex was removed' "removed provider in config.extraEnv fails" \
  "${FW_ARGS[@]}" --set firewall.firewall.config.extraEnv.DECISION_SERVICE_PROVIDER=vertex
for tag in internal-build-42 v3; do
  assert_render_fails_with 'DECISION_SERVICE_PROVIDER=azure_foundry was removed' "removed provider fails with the gateway tag $tag" \
    "${FW_ARGS[@]}" "${ENV_PROVIDER[@]}" --set-string "firewall.firewall.gateway.image.tag=$tag"
done
render_default "$TMP/pinned.yaml" "${FW_ARGS[@]}" "${ENV_PROVIDER[@]}" --set firewall.firewall.gateway.image.tag=v2.63.4
assert_env_value "$TMP/pinned.yaml" firewall gateway DECISION_SERVICE_PROVIDER azure_foundry \
  "a gateway pinned to v2 keeps its extraEnv provider"
render_default "$TMP/kept.yaml" "${FW_ARGS[@]}" --set 'firewall.firewall.gateway.extraEnv[0].name=DECISION_SERVICE_PROVIDER' \
  --set 'firewall.firewall.gateway.extraEnv[0].value=google'
assert_env_value "$TMP/kept.yaml" firewall gateway DECISION_SERVICE_PROVIDER google "a supported provider in extraEnv renders"
assert_render_fails_with 'requires firewall.firewall.workers.decision-model.enabled=true' "local provider needs the worker" \
  "${DECISION_ARGS[@]}" --set firewall.firewall.gateway.decision.provider=neuraltrust
assert_render_fails_with 'apiKeyExistingSecret.name is unused' "local provider rejects API keys" "${LOCAL_ARGS[@]}" "${KEY_ARGS[@]}"
assert_render_fails_with 'model must be nt-decision-1' "local provider rejects another model" "${LOCAL_ARGS[@]}" \
  --set firewall.firewall.gateway.decision.model=d1
assert_render_fails_with 'url is unused' "local provider rejects hosted URLs" "${LOCAL_ARGS[@]}" \
  --set firewall.firewall.gateway.decision.url=https://example.test
assert_render_fails_with 'remove DECISION_MODEL_WORKER_URL' "local worker endpoint cannot be redirected" "${LOCAL_ARGS[@]}" \
  --set 'firewall.firewall.gateway.extraEnv[0].name=DECISION_MODEL_WORKER_URL'
assert_render_fails_with 'remove DECISION_MODEL_WORKER_URL' "staged worker URL has one ConfigMap entry" \
  "${FW_ARGS[@]}" "${WORKER_ARGS[@]}" --set firewall.firewall.config.extraEnv.DECISION_MODEL_WORKER_URL=http://example.test
assert_render_fails_with 'cloudflareAccountId is required' "Cloudflare needs an account or URL" \
  "${DECISION_ARGS[@]}" "${KEY_ARGS[@]}" --set firewall.firewall.gateway.decision.provider=cloudflare
assert_render_fails_with 'apiKeyExistingSecret.name is unused' "identity auth rejects an unused API key" \
  "${DECISION_ARGS[@]}" "${KEY_ARGS[@]}" --set firewall.firewall.gateway.decision.provider=microsoft \
  --set firewall.firewall.gateway.decision.auth=entra
assert_render_fails_with 'remove DECISION_SERVICE_MODEL from gateway.extraEnv' "duplicate explicit decision env fails" \
  "${DECISION_ARGS[@]}" "${KEY_ARGS[@]}" \
  --set 'firewall.firewall.gateway.extraEnv[0].name=DECISION_SERVICE_MODEL' \
  --set 'firewall.firewall.gateway.extraEnv[0].value=custom-model'
assert_render_fails_with 'remove DECISION_SERVICE_MICROSOFT_ENTRA_SCOPE from gateway.extraEnv' "duplicate Entra scope fails" \
  "${DECISION_ARGS[@]}" --set firewall.firewall.gateway.decision.provider=microsoft \
  --set firewall.firewall.gateway.decision.auth=entra \
  --set firewall.firewall.gateway.decision.microsoftEntraScope=https://ai.azure.com/.default \
  --set 'firewall.firewall.gateway.extraEnv[0].name=DECISION_SERVICE_MICROSOFT_ENTRA_SCOPE' \
  --set 'firewall.firewall.gateway.extraEnv[0].value=https://other.example.test/.default'

# A DECISION_SERVICE_* setting the block does not manage stays in extraEnv.
out="$TMP/unmanaged.yaml"
render_default "$out" "${DECISION_ARGS[@]}" "${KEY_ARGS[@]}" \
  --set 'firewall.firewall.gateway.extraEnv[0].name=DECISION_SERVICE_TRUNCATE_CHARS' \
  --set 'firewall.firewall.gateway.extraEnv[0].value=4000'
assert_env_value "$out" firewall gateway DECISION_SERVICE_TRUNCATE_CHARS 4000 \
  "an unmanaged decision setting is accepted in gateway.extraEnv with the block on"
assert_env_value "$out" firewall gateway DECISION_SERVICE_DOUBLE_CHECK_TIMEOUT_S 10 \
  "the double-check budget defaults to the Firewall's 10 s"

# Legacy env remains usable with the first-class block off.
out="$TMP/legacy.yaml"
render_default "$out" "${FW_ARGS[@]}" \
  --set 'firewall.firewall.gateway.extraEnv[0].name=DECISION_SERVICE_MODEL' \
  --set 'firewall.firewall.gateway.extraEnv[0].value=legacy-model'
assert_env_value "$out" firewall gateway DECISION_SERVICE_MODEL legacy-model "legacy decision env still works"

# An unconfigured, undeployed Firewall cannot block a hosted-Firewall install.
render_default "$TMP/hosted.yaml" "${LOCAL_ARGS[@]}" --set global.firewall.deploy=false
assert_not_contains "$TMP/hosted.yaml" 'decision-model-worker|DECISION_MODEL_WORKER_URL' "hosted Firewall skips GPU worker"
assert_not_contains "$TMP/hosted.yaml" DECISION_SERVICE_ "hosted Firewall ignores local decision settings"
