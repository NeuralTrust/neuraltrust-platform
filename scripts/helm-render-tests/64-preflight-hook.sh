#!/usr/bin/env bash
# Render scenarios 64, 64b, 64c, 64d. Run through scripts/test-helm-render.sh.
source "$(dirname "$0")/lib.sh"
suite_full || exit 0

JOB=neuraltrust-platform-preflight

blue "==> Scenario 64: the preflight hook is opt-in"
out="$TMP/preflight-hook-off.yaml"
render_default "$out"
assert_not_contains "$out" "name: $JOB\$" "global.preflight is off by default: no hook Job"

blue "==> Scenario 64b: the hook checks what the release connects to"
out="$TMP/preflight-hook-on.yaml"
render_default "$out" --set global.preflight.enabled=true
job="$TMP/preflight-hook-job.yaml"
document_named_kind "$out" Job "$JOB" "$job"
assert_contains "$job" 'helm.sh/hook: pre-install,pre-upgrade' \
  "it runs before anything is replaced, as a pre-install/pre-upgrade hook"
assert_contains "$job" 'helm.sh/hook-weight: "-5"' \
  "it runs after the secrets generator (-10), so a generated password is there to check"
assert_contains "$job" 'helm.sh/hook-delete-policy: before-hook-creation,hook-succeeded' \
  "a failed run is kept for its log and replaced by the next attempt"
assert_contains "$job" 'automountServiceAccountToken: false' "the Job gets no Kubernetes API token"
assert_contains "$job" 'image: "?europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/ntctl:v[0-9.]+"?$' \
  "it runs the pinned ntctl image"
assert_contains "$job" '[-] --release=env:NTCTL_RELEASE$' "ntctl reads the release from NTCTL_RELEASE"
assert_contains "$job" '[-] --report=text$' "the log is for a person, and a failed check fails the Job"

# NTCTL_RELEASE carries the release's connection settings, never a credential.
# Values are no proof on their own: the hook renders the Secret templates again,
# so a generated password differs between its copy and the release's. So every
# credential key in it must be empty, and two passwords set in values must
# appear in the release's Secrets and nowhere in it. It also stays far below
# the 128 KiB Linux allows one environment variable.
PG_PASSWORD=preflight-scenario-postgres-value
REDIS_PASSWORD=preflight-scenario-redis-value
out="$TMP/preflight-hook-on.yaml"
render_default "$out" --set global.preflight.enabled=true \
  --set global.postgresql.password="$PG_PASSWORD" \
  --set global.redis.deploy=false --set global.redis.host=redis.example.com --set global.redis.password="$REDIS_PASSWORD"
ruby -ryaml -rbase64 -e '
  docs = []
  YAML.load_stream(File.read(ARGV.fetch(0), encoding: "UTF-8")) { |d| docs << d if d.is_a?(Hash) }
  job = docs.find { |d| d["kind"] == "Job" && d.dig("metadata", "name") == ARGV.fetch(1) }
  env = job.dig("spec", "template", "spec", "containers").fetch(0).fetch("env")
  release = env.find { |e| e["name"] == "NTCTL_RELEASE" }.fetch("value")
  abort "FAIL: NTCTL_RELEASE is #{release.bytesize} bytes, over 64 KiB" if release.bytesize > 65_536
  credential = /PASSWORD|TOKEN|SECRET|API_KEY|PRIVATE|JWT|ENCRYPTION/i
  checked = 0
  YAML.load_stream(release) do |d|
    next unless d.is_a?(Hash) && d["kind"] == "Secret"
    ((d["data"] || {}).merge(d["stringData"] || {})).each do |k, v|
      next unless k =~ credential
      checked += 1
      abort "FAIL: NTCTL_RELEASE carries a value for Secret #{d.dig("metadata", "name")} key #{k}" unless v.to_s.empty?
    end
  end
  abort "FAIL: NTCTL_RELEASE has no credential key, so nothing was checked" if checked.zero?
  rendered = docs.select { |d| d["kind"] == "Secret" }.flat_map do |s|
    (s["data"] || {}).values.map { |v| Base64.decode64(v.to_s) } + (s["stringData"] || {}).values.map(&:to_s)
  end
  ARGV.drop(2).each do |v|
    abort "FAIL: the release renders no Secret holding the value set in values" unless rendered.include?(v)
    abort "FAIL: NTCTL_RELEASE carries a password set in values" if release.include?(v) || release.include?(Base64.strict_encode64(v))
  end
  puts "\e[32mok  - NTCTL_RELEASE (#{release.bytesize} bytes) leaves its #{checked} credential keys empty and carries no password set in values\e[0m"
' "$out" "$JOB" "$PG_PASSWORD" "$REDIS_PASSWORD" || exit 1

blue "==> Scenario 64c: the hook pod reaches out as the release does"
out="$TMP/preflight-hook-reach.yaml"
render_default "$out" --set global.preflight.enabled=true \
  --set 'global.imagePullSecrets[0]=mirror-pull' \
  --set global.proxy.enabled=true --set global.proxy.httpsProxy=http://proxy.example.com:3128 \
  --set global.controlPlane.caSecretName=control-plane-ca
job="$TMP/preflight-hook-reach-job.yaml"
document_named_kind "$out" Job "$JOB" "$job"
assert_contains "$job" 'name: mirror-pull' "it pulls with the release's pull secret"
assert_contains "$job" 'http://proxy.example.com:3128' "it dials through the release's proxy"
assert_contains "$job" '[-] --ca-file=/etc/ntctl/ca/ca.crt$' "it trusts the control plane's private CA"
assert_contains "$job" 'secretName: control-plane-ca' "the CA comes from global.controlPlane.caSecretName"

blue "==> Scenario 64d: the hook sees the support telemetry region, and only when it is on"
support=(--set global.preflight.enabled=true --set global.deploymentMode=external --set watchdog.enabled=true)
out="$TMP/preflight-hook-support.yaml"
render_default "$out" "${support[@]}" \
  --set global.observability.supportTelemetry.enabled=true \
  --set global.observability.supportTelemetry.region=eu \
  --set global.observability.supportTelemetry.enrolment.existingSecret=support-enrolment
job="$TMP/preflight-hook-support-job.yaml"
document_named_kind "$out" Job "$JOB" "$job"
assert_contains "$job" 'config.yaml.supportTelemetry' "on: ntctl reads the region from the watchdog's config"
assert_contains "$job" 'region: eu' "on: the region is the one in the values"
assert_not_contains "$job" 'support-enrolment|ENROLMENT_TOKEN' "on: the hook is given nothing about the enrolment token"
out="$TMP/preflight-hook-support-off.yaml"
render_default "$out" "${support[@]}"
document_named_kind "$out" Job "$JOB" "$job"
assert_not_contains "$job" 'supportTelemetry' "off: nothing about support telemetry reaches the hook"
