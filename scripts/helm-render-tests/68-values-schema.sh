#!/usr/bin/env bash
# Render scenarios 68 to 68c. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

SCHEMA="$SOURCE_CHART_DIR/values.schema.json"

# Helm refuses an install or upgrade whose values break values.schema.json, so
# the schema may only refuse what the templates already refuse. Every scenario
# in this suite renders through the schema; these cover the schema itself, and
# docs/values-reference.md, which the same script generates.

blue "==> Scenario 68: values.schema.json and docs/values-reference.md match values.yaml"
if ! ruby "$SOURCE_CHART_DIR/scripts/generate-values-schema.rb" --check; then
  red "FAIL: a file generated from values.yaml is stale"
  exit 1
fi
green "ok  - both generated files are up to date"

# One value per assertion that breaks it. A new assertion in the schema needs a
# line here, which 68b then holds to the rule above in every deployment mode.
PROBES=(
  'global.deploymentMode="hybrd"'
  'global.email.provider="sendgrid"'
  'global.products.agentgateway=true'
  'global.products.trustgate="true"'
  'global.products.trustguard="true"'
  'global.products.dataPlane="true"'
)

blue "==> Scenario 68a: every assertion in the schema has a probe"
ruby -rjson - "$SCHEMA" "${PROBES[@]%%=*}" <<'RUBY' || exit 1
ANNOTATIONS = %w[$schema $comment title description default examples properties].freeze

def asserting(node, path = [])
  own = node.key?('propertyNames') ? ["#{path.join('.')}.*"] : []
  own << path.join('.') unless (node.keys - ANNOTATIONS - %w[propertyNames]).empty?
  own + node.fetch('properties', {}).flat_map { |k, v| asserting(v, path + [k]) }
end

schema = JSON.parse(File.read(ARGV.shift, encoding: 'UTF-8'))
missing = asserting(schema).reject do |path|
  ARGV.any? { |probe| path.end_with?('.*') ? probe.start_with?(path.delete_suffix('*')) : probe == path }
end
abort "FAIL: the schema asserts something 68b does not probe: #{missing.join(', ')}" unless missing.empty?
RUBY
green "ok  - no assertion without a probe"

blue "==> Scenario 68b: the schema refuses only what the templates refuse, in every mode"
for probe in "${PROBES[@]}"; do
  if helm template test "$CHART_DIR" -f "$CHART_DIR/values-required.yaml" --set-json "$probe" \
      >/dev/null 2>"$TMP/schema.err" \
    || ! grep -q "don't meet the specifications of the schema" "$TMP/schema.err"; then
    red "FAIL: the schema should refuse $probe"
    cat "$TMP/schema.err"
    exit 1
  fi
done
green "ok  - the schema refuses every probe"

# mode | values file. The mode goes in a values file, which --set-json overrides.
MODES=(
  "hybrid|values-required.yaml"
  "external|values-external.yaml.example"
  "saas|values-external.yaml.example"
  "dedicated|values-dedicated.yaml.example"
)
for entry in "${MODES[@]}"; do
  IFS='|' read -r mode file <<<"$entry"
  printf 'global:\n  deploymentMode: %s\n' "$mode" >"$TMP/mode.yaml"
  base=(template test "$CHART_DIR" --namespace default -f "$CHART_DIR/$file" -f "$TMP/mode.yaml")
  helm "${base[@]}" >/dev/null
  for probe in "${PROBES[@]}"; do
    if helm "${base[@]}" --set-json "$probe" --skip-schema-validation >/dev/null 2>&1; then
      red "FAIL: $mode: the templates render $probe, so the schema must not refuse it"
      exit 1
    fi
  done
  green "ok  - $mode: the templates refuse every probe too"
done

blue "==> Scenario 68c: the schema names the valid product keys and stays permissive"
assert_render_fails_with "value must be one of 'trustgate', 'trustguard', 'dataPlane'" \
  "global.products.agentgateway: the error names the valid keys" \
  --set global.products.agentgateway=true
# Flux valuesFrom and Helmfile pass booleans and numbers as strings, and Helm
# has always ignored unknown keys.
render_default "$TMP/schema-permissive.yaml" \
  --set-string global.autoGenerateSecrets=true --set-string global.postgresql.port=5432 \
  --set global.notAKey.nested=true --set-json 'global.email.provider=null' \
  --set-json 'global.deploymentMode=""'
green "ok  - strings for booleans and numbers, unknown keys, null and empty values render"
