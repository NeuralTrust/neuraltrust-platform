#!/usr/bin/env bash
# Render scenarios 50, 50b-50i. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

# global.controlPlaneTokenSigning gives control-plane-api, the app and the
# watchdog's usage export one dedicated key for control-plane tokens. `auto`
# turns it on for a new install. A `helm upgrade` of a release without the key
# must not mention it at all: the app and control-plane-api would restart to
# start signing with a key the operator never asked for.
blue "==> Scenario 50: control-plane token signing key"

EXTERNAL=(--set global.deploymentMode=external --set global.domain=example.com)
USAGE_EXPORT=(--set watchdog.enabled=true --set watchdog.usageExport.enabled=true)
KEY=CONTROL_PLANE_TOKEN_SIGNING_KEY

assert_signing_on() {
  local out="$1" when="$2"
  assert_platform_key "$out" present "$KEY" "$when: platform-secrets carries $KEY"
  assert_env_value "$out" control-plane-api control-plane-api "$KEY" \
    "secretKeyRef:platform-secrets/$KEY" "$when: control-plane-api verifies with the shared key"
  assert_env_value "$out" control-plane-api control-plane-api CONTROL_PLANE_TOKEN_ALLOWED_ISSUERS \
    "app,watchdog" "$when: control-plane-api accepts the app and the watchdog as issuers"
  assert_env_value "$out" control-plane-app app "$KEY" \
    "secretKeyRef:platform-secrets/$KEY" "$when: the app signs with the same key"
  assert_env_value "$out" neuraltrust-watchdog watchdog "$KEY" \
    "secretKeyRef:platform-secrets/$KEY" "$when: usage export signs with the same key"
}

out50="$TMP/cp-token-signing-install.yaml"
render_default "$out50" "${EXTERNAL[@]}" "${USAGE_EXPORT[@]}"
assert_signing_on "$out50" "new install, no setting"

# Without a cluster `lookup` finds nothing: a release that never had the key.
out50g="$TMP/cp-token-signing-upgrade.yaml"
render_default "$out50g" "${EXTERNAL[@]}" "${USAGE_EXPORT[@]}" --is-upgrade
assert_not_contains "$out50g" "CONTROL_PLANE_TOKEN_" \
  "upgrade without the key: no key, no issuer list, no Secret entry"

out50h="$TMP/cp-token-signing-upgrade-auto.yaml"
render_default "$out50h" "${EXTERNAL[@]}" "${USAGE_EXPORT[@]}" --is-upgrade \
  --set-string global.controlPlaneTokenSigning.enabled=auto
assert_not_contains "$out50h" "CONTROL_PLANE_TOKEN_" \
  "enabled: auto, spelled out, is the default"

out50b="$TMP/cp-token-signing-upgrade-on.yaml"
render_default "$out50b" "${EXTERNAL[@]}" "${USAGE_EXPORT[@]}" --is-upgrade \
  --set global.controlPlaneTokenSigning.enabled=true
assert_signing_on "$out50b" "upgrade with enabled: true"

out50i="$TMP/cp-token-signing-install-off.yaml"
render_default "$out50i" "${EXTERNAL[@]}" "${USAGE_EXPORT[@]}" \
  --set global.controlPlaneTokenSigning.enabled=false
assert_not_contains "$out50i" "CONTROL_PLANE_TOKEN_" \
  "enabled: false keeps a new install without the key"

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

# Hybrid hosts no control-plane-api, so a generated key would match nothing,
# with `auto` or with the flag set.
render_default "$TMP/cp-token-signing-hybrid-auto.yaml" "${USAGE_EXPORT[@]}"
assert_not_contains "$TMP/cp-token-signing-hybrid-auto.yaml" "CONTROL_PLANE_TOKEN_" \
  "hybrid: auto generates and wires nothing"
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
