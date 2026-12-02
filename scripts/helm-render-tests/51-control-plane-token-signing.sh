#!/usr/bin/env bash
# Render scenarios 50, 50b-50f. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

# global.controlPlaneTokenSigning gives control-plane-api, the app and the
# watchdog's usage export one dedicated key for control-plane tokens. It is
# opt-in: an app that signs with the key breaks against a control-plane-api
# that cannot verify it, so a default render must not mention the key at all.
blue "==> Scenario 50: control-plane token signing key"

EXTERNAL=(--set global.deploymentMode=external --set global.domain=example.com)
USAGE_EXPORT=(--set watchdog.enabled=true --set watchdog.usageExport.enabled=true)
KEY=CONTROL_PLANE_TOKEN_SIGNING_KEY

out50="$TMP/cp-token-signing-off.yaml"
render_default "$out50" "${EXTERNAL[@]}" "${USAGE_EXPORT[@]}"
assert_not_contains "$out50" "CONTROL_PLANE_TOKEN_" \
  "off by default: no key, no issuer list, no Secret entry"

out50b="$TMP/cp-token-signing-on.yaml"
render_default "$out50b" "${EXTERNAL[@]}" "${USAGE_EXPORT[@]}" \
  --set global.controlPlaneTokenSigning.enabled=true
assert_platform_key "$out50b" present "$KEY" "on: platform-secrets carries $KEY"
assert_env_value "$out50b" control-plane-api control-plane-api "$KEY" \
  "secretKeyRef:platform-secrets/$KEY" "on: control-plane-api verifies with the shared key"
assert_env_value "$out50b" control-plane-api control-plane-api CONTROL_PLANE_TOKEN_ALLOWED_ISSUERS \
  "app,watchdog" "on: control-plane-api accepts the app and the watchdog as issuers"
assert_env_value "$out50b" control-plane-app app "$KEY" \
  "secretKeyRef:platform-secrets/$KEY" "on: the app signs with the same key"
assert_env_value "$out50b" neuraltrust-watchdog watchdog "$KEY" \
  "secretKeyRef:platform-secrets/$KEY" "on: usage export signs with the same key"

# A string "false" (Flux valuesFrom, --set-string) must stay off.
out50c="$TMP/cp-token-signing-string-false.yaml"
render_default "$out50c" "${EXTERNAL[@]}" "${USAGE_EXPORT[@]}" \
  --set-string global.controlPlaneTokenSigning.enabled=false
assert_not_contains "$out50c" "CONTROL_PLANE_TOKEN_" \
  "string \"false\" keeps the key off"

# With the shared Secret out of play, consumers fall back to the per-service
# Secret, so the key has to be written there.
out50d="$TMP/cp-token-signing-legacy.yaml"
render_default "$out50d" "${EXTERNAL[@]}" \
  --set global.controlPlaneTokenSigning.enabled=true \
  --set global.platformSecret.enabled=false
assert_secret_key "$out50d" control-plane-secrets present "$KEY" \
  "legacy Secrets: control-plane-secrets carries $KEY"
assert_env_value "$out50d" control-plane-api control-plane-api "$KEY" \
  "secretKeyRef:control-plane-secrets/$KEY" "legacy Secrets: control-plane-api reads it there"

# Hybrid hosts no control-plane-api, so a generated key would match nothing.
out50e="$TMP/cp-token-signing-hybrid.yaml"
render_default "$out50e" "${USAGE_EXPORT[@]}" \
  --set global.controlPlaneTokenSigning.enabled=true
assert_not_contains "$out50e" "CONTROL_PLANE_TOKEN_" \
  "hybrid: the flag generates and wires nothing"

# ...but an operator Secret reaches the hosted control plane's key.
out50f="$TMP/cp-token-signing-hybrid-override.yaml"
render_default "$out50f" "${USAGE_EXPORT[@]}" \
  --set watchdog.usageExport.controlPlaneTokenSigningKey.existingSecret=hosted-control-plane-key
assert_env_value "$out50f" neuraltrust-watchdog watchdog "$KEY" \
  "secretKeyRef:hosted-control-plane-key/$KEY" "hybrid: usage export reads an operator Secret"
