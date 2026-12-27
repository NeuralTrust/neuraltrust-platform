#!/usr/bin/env bash
# Render scenario 67. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

# ---------------------------------------------------------------------------
# 67. Every workload sets a seccomp profile, on the pod or on each container
#     (AUT-1178). Pod Security "restricted" requires one, and a workload added
#     without it goes unnoticed on clusters that do not enforce that level.
#
#     The in-cluster Firewall (global.firewall.deploy) is out of scope and off in
#     every render here: it runs as root by default, so "restricted" rejects it
#     with or without a profile.
# ---------------------------------------------------------------------------
blue "==> Scenario 67: every workload sets a seccomp profile"

# assert_seccomp <render> <message> <workload that must render>...
assert_seccomp() {
  local file="$1" msg="$2" result
  shift 2
  if ! result="$(ruby -ryaml - "$file" "$@" <<'RUBY'
file, *required = ARGV
KINDS = %w[Deployment StatefulSet DaemonSet ReplicaSet Job CronJob Pod].freeze
ALLOWED = %w[RuntimeDefault Localhost].freeze
profile = ->(spec) { ALLOWED.include?(spec.dig("securityContext", "seccompProfile", "type")) }
seen = []
missing = []
YAML.load_stream(File.read(file)) do |doc|
  next unless doc.is_a?(Hash) && KINDS.include?(doc["kind"])
  id = "#{doc["kind"]}/#{doc.dig("metadata", "name")}"
  seen << id
  spec = doc["spec"]
  spec = spec.dig("jobTemplate", "spec") if doc["kind"] == "CronJob"
  template = doc["kind"] == "Pod" ? doc : spec["template"]
  pod = template["spec"]
  next if profile.call(pod)
  containers = (pod["initContainers"] || []) + pod["containers"]
  bare = containers.reject { |c| profile.call(c) }.map { |c| c["name"] }
  missing << "#{id} (#{bare.join(", ")})" unless bare.empty?
end
(required - seen).each { |id| puts "not rendered: #{id}" }
missing.each { |id| puts "no seccompProfile: #{id}" }
exit((required - seen).empty? && missing.empty? ? 0 : 1)
RUBY
  )"; then
    red "FAIL: $msg"
    red "$result"
    exit 1
  fi
  green "ok  - $msg"
}

CONTROL_PLANE=(Deployment/control-plane-api Deployment/control-plane-app)

out67="$TMP/scenario-67.yaml"
render_default "$out67"
assert_seccomp "$out67" "hybrid: every workload sets a seccomp profile"

render_default "$out67" --set global.deploymentMode=external
assert_seccomp "$out67" "external: every workload sets a seccomp profile" \
  "${CONTROL_PLANE[@]}"

render_default "$out67" --set global.deploymentMode=external \
  --set global.secrets.generator.enabled=true
assert_seccomp "$out67" "external with the secrets generator: every workload sets a seccomp profile" \
  "${CONTROL_PLANE[@]}"

# The optional workloads: DataBridge, watchdog, the collector and the backup.
render_default "$out67" \
  --set global.deploymentMode=saas \
  --set global.domain=cp.example.com \
  --set watchdog.enabled=true \
  --set global.observability.enabled=true \
  --set clickhouse.backup.enabled=true
assert_seccomp "$out67" "saas with every optional workload: every workload sets a seccomp profile" \
  "${CONTROL_PLANE[@]}" Deployment/databridge StatefulSet/neuraltrust-watchdog \
  Deployment/otel-collector StatefulSet/clickhouse CronJob/clickhouse-backup
