#!/usr/bin/env bash
# Render scenario 55. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

# ---------------------------------------------------------------------------
# 55. TrustGuard knows the hosts TrustGate serves MCP on.
#
# TrustGuard places an agent hook's MCP call through TrustGate on its server
# only when TRUSTGUARD_V2_TRUSTGATE_MCP_HOSTS names TrustGate's MCP domains.
# With TrustGate in the release and no explicit trustguard value, TrustGuard
# reads TrustGate's own MCP_BASE_DOMAIN, so an overridden
# agentgateway.config.mcpBaseDomain is followed too. Without TrustGate nothing
# is guessed.
blue "==> Scenario 55: TrustGuard knows the hosts TrustGate serves MCP on"

# mcp_hosts_seen <rendered> <deployment> <container>: the setting as the
# container gets it, and from where: "env <value>", "configMapKeyRef:<map>/<key>
# <value in the same render>", "envFrom:<map> <value>" or "unset".
mcp_hosts_seen() {
  ruby -ryaml -e '
    name = "TRUSTGUARD_V2_TRUSTGATE_MCP_HOSTS"
    docs = []
    YAML.load_stream(File.read(ARGV.fetch(0), encoding: "UTF-8")) { |d| docs << d if d.is_a?(Hash) }
    dep = docs.find { |d| d["kind"] == "Deployment" && d.dig("metadata", "name") == ARGV.fetch(1) }
    abort "no Deployment #{ARGV[1]}" unless dep
    ctr = (dep.dig("spec", "template", "spec", "containers") || []).find { |c| c["name"] == ARGV.fetch(2) }
    abort "no container #{ARGV[2]}" unless ctr
    maps = {}
    docs.each { |d| maps[d.dig("metadata", "name")] = d["data"] || {} if d["kind"] == "ConfigMap" }
    entries = (ctr["env"] || []).select { |e| e["name"] == name }
    abort "#{entries.size} env entries named #{name}" if entries.size > 1
    entry = entries.first
    if entry && entry.key?("value")
      puts "env #{entry["value"]}"
    elsif entry
      ref = entry.dig("valueFrom", "configMapKeyRef")
      abort "unexpected valueFrom: #{entry.inspect}" unless ref
      abort "the configMapKeyRef is not optional" unless ref["optional"] == true
      puts "configMapKeyRef:#{ref["name"]}/#{ref["key"]} #{maps.dig(ref["name"], ref["key"]) || "(missing)"}"
    else
      from = (ctr["envFrom"] || []).map { |s| s.dig("configMapRef", "name") }.compact.find { |m| maps.dig(m, name) }
      puts(from ? "envFrom:#{from} #{maps[from][name]}" : "unset")
    end
  ' "$@"
}

expect_mcp_hosts() {
  local rendered="$1" deployment="$2" container="$3" want="$4" msg="$5" got
  if ! got="$(mcp_hosts_seen "$rendered" "$deployment" "$container")"; then
    red "FAIL: $msg"
    exit 1
  fi
  if [[ "$got" != "$want" ]]; then
    red "FAIL: $msg"
    red "  want: $want"
    red "  got:  $got"
    exit 1
  fi
  green "ok  - $msg"
}

from_trustgate="configMapKeyRef:agentgateway-env-vars/MCP_BASE_DOMAIN"

out55="$TMP/scenario-55-default.yaml"
render_default "$out55" --set global.deploymentMode=external --set global.domain=example.com
expect_mcp_hosts "$out55" trustguard-data-plane data-plane "$from_trustgate mcp.example.com" \
  "external: the data plane reads TrustGate's MCP_BASE_DOMAIN"
expect_mcp_hosts "$out55" trustguard-control-plane control-plane "$from_trustgate mcp.example.com" \
  "external: the control plane reads TrustGate's MCP_BASE_DOMAIN"

out55gw="$TMP/scenario-55-trustgate-domain.yaml"
render_default "$out55gw" --set global.deploymentMode=external --set global.domain=example.com \
  --set agentgateway.config.mcpBaseDomain=mcp.corp.example
expect_mcp_hosts "$out55gw" trustguard-data-plane data-plane "$from_trustgate mcp.corp.example" \
  "an overridden agentgateway.config.mcpBaseDomain is followed"

out55hy="$TMP/scenario-55-hybrid.yaml"
render_default "$out55hy" --set global.deploymentMode=hybrid --set global.domain=example.com
expect_mcp_hosts "$out55hy" trustguard-data-plane data-plane "$from_trustgate mcp.example.com" \
  "hybrid with TrustGate: the data plane reads TrustGate's MCP_BASE_DOMAIN"

out55ov="$TMP/scenario-55-override.yaml"
render_default "$out55ov" --set global.deploymentMode=external --set global.domain=example.com \
  --set 'trustguard.config.trustgateMcpHosts= mcp.corp.example '
expect_mcp_hosts "$out55ov" trustguard-data-plane data-plane "envFrom:trustguard-env-vars mcp.corp.example" \
  "an explicit host wins on the data plane"
expect_mcp_hosts "$out55ov" trustguard-control-plane control-plane "envFrom:trustguard-env-vars mcp.corp.example" \
  "an explicit host wins on the control plane"

out55ls="$TMP/scenario-55-list.yaml"
render_default "$out55ls" --set global.deploymentMode=external --set global.domain=example.com \
  --set 'trustguard.config.trustgateMcpHosts={mcp.corp.example,mcp.eu.corp.example}'
expect_mcp_hosts "$out55ls" trustguard-data-plane data-plane \
  "envFrom:trustguard-env-vars mcp.corp.example,mcp.eu.corp.example" "a list of hosts is rendered comma-separated"

out55ex="$TMP/scenario-55-extra-env.yaml"
render_default "$out55ex" --set global.deploymentMode=external --set global.domain=example.com \
  --set 'trustguard.dataPlane.extraEnv[0].name=TRUSTGUARD_V2_TRUSTGATE_MCP_HOSTS' \
  --set 'trustguard.dataPlane.extraEnv[0].value=mcp.ops.example'
expect_mcp_hosts "$out55ex" trustguard-data-plane data-plane "env mcp.ops.example" \
  "an extraEnv entry is kept and not duplicated"

out55off="$TMP/scenario-55-no-trustgate.yaml"
render_default "$out55off" --set global.deploymentMode=external --set global.domain=example.com \
  --set global.products.trustgate=false
expect_mcp_hosts "$out55off" trustguard-data-plane data-plane "unset" \
  "external without TrustGate: no host is guessed"

out55hyoff="$TMP/scenario-55-hybrid-no-trustgate.yaml"
render_default "$out55hyoff" --set global.deploymentMode=hybrid --set global.domain=example.com \
  --set global.products.trustgate=false
expect_mcp_hosts "$out55hyoff" trustguard-data-plane data-plane "unset" \
  "hybrid without TrustGate: no host is guessed"

out55hyov="$TMP/scenario-55-hybrid-no-trustgate-override.yaml"
render_default "$out55hyov" --set global.deploymentMode=hybrid --set global.domain=example.com \
  --set global.products.trustgate=false --set trustguard.config.trustgateMcpHosts=mcp.corp.example
expect_mcp_hosts "$out55hyov" trustguard-data-plane data-plane "envFrom:trustguard-env-vars mcp.corp.example" \
  "hybrid without TrustGate: an explicit host is still rendered"
