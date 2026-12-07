#!/usr/bin/env bash
# Run through scripts/test-helm-render.sh.
source "$(dirname "$0")/lib.sh"
suite_full || exit 0

blue "==> Scenario 53: schema preflight hook for a PostgreSQL you provision"

BYO=(--set global.deploymentMode=external --set global.postgresql.deploy=false
  --set global.postgresql.host=pg.example.com)
JOB=postgresql-schema-preflight

# label:schema:prefix:secret/key for every check the rendered script runs, with
# each env var it reads present in the pod, or nothing when the Job is absent.
preflight_checks() {
  ruby -ryaml -e '
    docs = []
    YAML.load_stream(File.read(ARGV.fetch(0), encoding: "UTF-8")) { |d| docs << d if d.is_a?(Hash) }
    job = docs.find { |d| d["kind"] == "Job" && d.dig("metadata", "name") == ARGV.fetch(1) }
    exit 0 if job.nil?
    container = job.dig("spec", "template", "spec", "containers").fetch(0)
    envs = (container["env"] || []).map { |e| e["name"] }
    calls = container["command"].fetch(2).scan(/^check "([^"]+)" "([^"]+)" "([^"]+)" "([^"]+)" "([^"]+)"$/)
    calls.each do |label, schema, prefix, secret, key|
      %w[HOST PORT USER DB SSLMODE PASSWORD].each do |s|
        abort "#{label}: #{prefix}_#{s} is not wired into the pod" unless envs.include?("#{prefix}_#{s}")
      end
      puts "#{label}:#{schema}:#{prefix}:#{secret}/#{key}"
    end
  ' "$1" "$JOB"
}

assert_checks() {
  local file="$1" expected="$2" msg="$3" got
  got="$(preflight_checks "$file" | tr '\n' ' ' | sed 's/ $//')"
  if [[ "$got" != "$expected" ]]; then
    red "FAIL: $msg"
    red "  expected: ${expected:-<no Job>}"
    red "  got:      ${got:-<no Job>}"
    exit 1
  fi
  green "ok  - $msg"
}

out="$TMP/preflight-byo.yaml"
render_default "$out" "${BYO[@]}"
assert_checks "$out" \
  "console:inventory:CONSOLE:postgresql-secrets/POSTGRES_PASSWORD trustguard:v2:TRUSTGUARD:trustguard-secrets/DB_PASSWORD" \
  "external on your own PostgreSQL checks the console and TrustGuard roles"
job="$TMP/preflight-job.yaml"
document_named_kind "$out" Job "$JOB" "$job"
assert_contains "$job" 'helm.sh/hook: pre-install,pre-upgrade' \
  "it runs before anything is replaced, as a pre-install/pre-upgrade hook"
assert_contains "$job" 'helm.sh/hook-delete-policy: before-hook-creation,hook-succeeded' \
  "a failed run is kept for its log and replaced by the next attempt"
assert_contains "$job" 'automountServiceAccountToken: false' \
  "the Job gets no Kubernetes API token"
assert_occurrences "$job" 'optional: true' 7 \
  "every Secret reference is optional, so a Secret not created yet skips a check instead of wedging the hook"
assert_env_value "$out" "$JOB" preflight CONSOLE_USER "secretKeyRef:postgresql-secrets/POSTGRES_USER" \
  "the console check reads the role from the Secret the console reads"
assert_env_value "$out" "$JOB" preflight TRUSTGUARD_HOST "pg.example.com" \
  "TrustGuard inherits global.postgresql.host, as its ConfigMap does"
assert_env_value "$out" "$JOB" preflight TRUSTGUARD_USER "trustguard" \
  "TrustGuard's default role"
assert_contains "$job" "has_database_privilege\(current_user, current_database\(\), 'CREATE'\)" \
  "the check is CREATE on the database, which CREATE SCHEMA needs"
assert_not_contains "$job" 'GRANT [A-Z]+ ON DATABASE :|ALTER DATABASE :|CREATE SCHEMA :' \
  "the Job only reads: the GRANT is printed for the operator, never run"

# A pinned password stays in the service's Secret, never in the Job spec.
out="$TMP/preflight-pinned.yaml"
render_default "$out" "${BYO[@]}" --set trustguard.database.password=pinned-pw-value
document_named_kind "$out" Job "$JOB" "$job"
assert_not_contains "$job" 'pinned-pw-value' "a password set in values never reaches the Job spec"

# Per-service overrides and operator Secrets are followed.
out="$TMP/preflight-overrides.yaml"
render_default "$out" "${BYO[@]}" \
  --set global.postgresql.passwordSecret.name=cp-pg --set global.postgresql.passwordSecret.key=pw \
  --set trustguard.database.existingSecret.name=tg-pg --set trustguard.database.existingSecret.key=password \
  --set trustguard.database.host=tg.example.com --set trustguard.database.user=tg_role \
  --set trustguard.database.name=tg_db
assert_checks "$out" \
  "console:inventory:CONSOLE:cp-pg/pw trustguard:v2:TRUSTGUARD:tg-pg/password" \
  "operator Secrets for the passwords are read where the services read them"
assert_env_value "$out" "$JOB" preflight TRUSTGUARD_HOST "tg.example.com" "trustguard.database.host wins"
assert_env_value "$out" "$JOB" preflight TRUSTGUARD_USER "tg_role" "trustguard.database.user wins"
assert_env_value "$out" "$JOB" preflight TRUSTGUARD_DB "tg_db" "trustguard.database.name wins"

# TrustGuard off: only the console is checked.
out="$TMP/preflight-no-trustguard.yaml"
render_default "$out" "${BYO[@]}" --set global.products.trustguard=false
assert_checks "$out" "console:inventory:CONSOLE:postgresql-secrets/POSTGRES_PASSWORD" \
  "a TrustGuard that is not deployed is not checked"

# Nothing renders where the check does not apply.
for args in \
  "--set global.deploymentMode=external" \
  "--set global.deploymentMode=external --set global.postgresql.deploy=false --set global.postgresql.host=pg.example.com --set global.postgresql.schemaPreflight.enabled=false" \
  "--set global.deploymentMode=external --set global.postgresql.deploy=false --set global.postgresql.host=pg.example.com --set global.postgresql.managedBootstrap.enabled=true --set global.postgresql.managedBootstrap.adminSecret.name=pg-admin" \
  "--set global.deploymentMode=external --set global.postgresql.deploy=false --set global.postgresql.host=pg.example.com --set global.postgresql.authMode=iam --set global.postgresql.awsRegion=eu-west-1" \
  "--set global.deploymentMode=saas --set global.postgresql.deploy=false --set global.postgresql.host=pg.example.com"; do
  out="$TMP/preflight-off.yaml"
  # shellcheck disable=SC2086 # deliberate word splitting of the flag list above
  render_default "$out" $args
  assert_checks "$out" "" "no preflight Job with: $args"
done

out="$TMP/preflight-hybrid.yaml"
render_default "$out"
assert_not_contains "$out" "name: $JOB" "hybrid renders no preflight Job"
