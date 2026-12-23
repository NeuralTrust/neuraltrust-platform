#!/usr/bin/env bash
# Render scenarios 67, 67b, 67c, 67d, 67e. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

# global.productUpdates turns on the product newsletter in the console: the app
# asks each user once and sends only the email and answer of those who say yes
# to NeuralTrust's PostHog. Off, the console must carry no PostHog env at all.

KEY="phc_fixture"

blue "==> Scenario 67: off by default, the console has no PostHog env"
out67="$TMP/product-updates-off.yaml"
render_default "$out67" --set global.deploymentMode=external
for name in POSTHOG_KEY POSTHOG_HOST POSTHOG_DEPLOYMENT; do
  assert_env_value "$out67" control-plane-app app "$name" ABSENT \
    "product updates off: no $name on the console"
done

blue "==> Scenario 67b: on, the console gets the key, the regional host and the switch"
out67b="$TMP/product-updates-on.yaml"
render_default "$out67b" \
  --set global.deploymentMode=external \
  --set global.productUpdates.enabled=true \
  --set global.productUpdates.projectKey="$KEY"
assert_env_value "$out67b" control-plane-app app POSTHOG_KEY "$KEY" \
  "product updates on: POSTHOG_KEY is the project key"
assert_env_value "$out67b" control-plane-app app POSTHOG_HOST "https://eu.i.posthog.com" \
  "product updates on: POSTHOG_HOST is the EU host by default"
assert_env_value "$out67b" control-plane-app app POSTHOG_DEPLOYMENT external \
  "product updates on: POSTHOG_DEPLOYMENT switches the newsletter on"
assert_env_value "$out67b" control-plane-app app DEPLOYMENT_MODE external \
  "product updates on: the app stays in external mode, which keeps analytics off"

out67us="$TMP/product-updates-us.yaml"
render_default "$out67us" \
  --set global.deploymentMode=external \
  --set global.saasRegion=us \
  --set global.productUpdates.enabled=true \
  --set global.productUpdates.projectKey="$KEY"
assert_env_value "$out67us" control-plane-app app POSTHOG_HOST "https://us.i.posthog.com" \
  "product updates on: saasRegion us picks the US host"

blue "==> Scenario 67c: the console's own extraEnv still wins"
out67c="$TMP/product-updates-extraenv.yaml"
render_default "$out67c" \
  --set global.deploymentMode=external \
  --set global.productUpdates.enabled=true \
  --set global.productUpdates.projectKey="$KEY" \
  --set 'control-plane-app.controlPlane.components.app.extraEnv[0].name=POSTHOG_HOST' \
  --set 'control-plane-app.controlPlane.components.app.extraEnv[0].value=https://posthog-proxy.example.com'
assert_occurrences "$out67c" '^        - name: POSTHOG_HOST$' 1 \
  "product updates: POSTHOG_HOST emitted once when extraEnv sets it"
assert_env_value "$out67c" control-plane-app app POSTHOG_HOST "https://posthog-proxy.example.com" \
  "product updates: the extraEnv POSTHOG_HOST is the one kept"

blue "==> Scenario 67d: incomplete or misplaced settings fail the render"
assert_render_fails_with 'global.productUpdates.projectKey must be the PostHog project key' \
  "product updates on without a project key fails" \
  --set global.deploymentMode=external \
  --set global.productUpdates.enabled=true
assert_render_fails_with 'global.productUpdates.enabled applies only where the console runs in this cluster' \
  "product updates on in hybrid fails" \
  --set global.productUpdates.enabled=true \
  --set global.productUpdates.projectKey="$KEY"

blue "==> Scenario 67e: saas mode runs the console here too"
out67saas="$TMP/product-updates-saas.yaml"
render_default "$out67saas" \
  --set global.deploymentMode=saas \
  --set global.productUpdates.enabled=true \
  --set global.productUpdates.projectKey="$KEY"
assert_env_value "$out67saas" control-plane-app app POSTHOG_KEY "$KEY" \
  "product updates on in saas mode: the console gets the project key"
