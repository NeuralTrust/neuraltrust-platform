#!/usr/bin/env bash
# Render scenario 69. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

# ---------------------------------------------------------------------------
# 69. The next steps NOTES.txt prints match the release: the DNS records are the
#     hosts it serves, and every readiness command names Deployments it renders.
# ---------------------------------------------------------------------------
blue "==> Scenario 69: NOTES next steps (DNS records, readiness commands)"

# "host Kind/name" for everything the release serves, from the manifests.
served_hosts() {
  ruby -ryaml -e '
    lb = { "agentgateway-admin-configsync" => "agentgateway-configsync", "databridge-southbound" => "databridge",
           "trustguard-control-plane-configsync" => "trustguard-configsync" }
    puts YAML.load_stream(File.read(ARGV.fetch(0))).compact.flat_map { |d|
      spec = d["spec"]
      hosts = case d["kind"]
              when "Ingress" then spec["rules"].map { |r| r["host"] }
              when "HTTPRoute" then spec["hostnames"]
              when "Route" then [(spec["wildcardPolicy"] == "Subdomain" ? "*." : "") + spec["host"]]
              when "Service" then spec["type"] == "LoadBalancer" ? [lb.fetch(d["metadata"]["name"]) + ".platform.example.com"] : []
              else []
              end
      hosts.map { |h| "#{h} #{d["kind"]}/#{d["metadata"]["name"]}" }
    }.sort' "$1"
}

noted_hosts() { awk '$2 ~ /^(Ingress|HTTPRoute|Route|Service)\// {print $1, $2}' "$1" | sort; }

assert_next_steps() {
  local name="$1"
  shift
  local out="$TMP/next-$name.yaml" notes="$TMP/next-$name-notes.txt" served noted deployment
  render_default "$out" "$@"
  render_notes "$notes" "$@"
  served="$(served_hosts "$out")"
  noted="$(noted_hosts "$notes")"
  if [[ -z "$served" || "$served" != "$noted" ]]; then
    red "FAIL: $name: the DNS records are the hosts the release serves"
    diff <(echo "$served") <(echo "$noted") | head -20
    exit 1
  fi
  green "ok  - $name: the DNS records are the hosts the release serves"
  local count=0 deployments
  deployments="$(ruby -ryaml -e 'puts YAML.load_stream(File.read(ARGV.fetch(0))).compact.select { |d| d["kind"] == "Deployment" }.map { |d| d["metadata"]["name"] }' "$out")"
  for deployment in $(grep -oE ' deployment/[a-z0-9-]+' "$notes" | cut -d/ -f2 | sort -u); do
    grep -qx -- "$deployment" <<< "$deployments" || { red "FAIL: $name: no Deployment $deployment in the release"; exit 1; }
    count=$((count + 1))
  done
  ((count > 0)) || { red "FAIL: $name: no readiness command"; exit 1; }
  green "ok  - $name: the readiness commands name $count Deployments of the release"
}

domain=(--set global.domain=platform.example.com)
gateway=(
  --set global.ingress.provider=gateway-api
  --set 'global.ingress.gatewayApi.parentRefs[0].name=shared'
  --set 'global.ingress.gatewayApi.parentRefs[0].namespace=gateway-system'
)
for mode in hybrid external saas; do
  assert_next_steps "$mode-ingress" --set global.deploymentMode="$mode" "${domain[@]}"
  assert_next_steps "$mode-gateway-api" --set global.deploymentMode="$mode" "${domain[@]}" "${gateway[@]}"
  assert_next_steps "$mode-openshift" --set global.deploymentMode="$mode" "${domain[@]}" --set global.platform=openshift
done
assert_contains "$TMP/next-saas-gateway-api-notes.txt" 'kubectl get gateway shared -n gateway-system' \
  "gateway-api: the address comes from the Gateway"
assert_contains "$TMP/next-saas-openshift-notes.txt" 'the router.s wildcard DNS covers them' \
  "openshift: hosts under the apps domain need no record"
assert_not_contains "$TMP/next-hybrid-ingress-notes.txt" 'Console:' \
  "hybrid: no readiness command for the hosted console"

# Renamed Deployments, and a product switched off.
assert_next_steps renamed "${domain[@]}" --set agentgateway.dataPlane.name=gateway-proxy --set agentgateway.mcp.enabled=false
assert_contains "$TMP/next-renamed-notes.txt" 'deployment/gateway-proxy$' \
  "renamed: the readiness command follows the Deployment name"
notes69="$TMP/next-trustguard-only.txt"
render_notes "$notes69" "${domain[@]}" --set global.products.trustgate=false --set global.products.dataPlane=false
assert_contains "$notes69" '^     TrustGuard: ' "TrustGuard only: its readiness command"
assert_not_contains "$notes69" '^     (TrustGate|Data plane API): ' "TrustGuard only: no command for the other products"

# Nothing exposed, and hosts without a domain.
render_notes "$notes69" "${domain[@]}" --set agentgateway.ingress.enabled=false --set trustguard.ingress.enabled=false \
  --set data-plane-api.dataPlane.components.api.ingress.enabled=false
assert_contains "$notes69" '1\. Check that each product is ready' "no Ingress: the steps start at readiness"
assert_not_contains "$notes69" 'DNS records' "no Ingress: no DNS step"
render_notes "$notes69" --set global.domain=
assert_contains "$notes69" 'Give these a host name.*Ingress/trustguard' "no domain: NOTES asks for a host name"
assert_not_contains "$notes69" 'DNS records' "no domain: no record without a name"
render_notes "$notes69" --set global.domain= "${gateway[@]}"
assert_contains "$notes69" 'Give these a host name.*HTTPRoute/agentgateway-gateway, HTTPRoute/agentgateway-mcp' \
  "gateway-api, no domain: NOTES names the routes left with only a wildcard"
render_notes "$notes69" --set global.domain= --set global.deploymentMode=external --set global.platform=openshift \
  --set control-plane-app.controlPlane.components.app.ingress.enabled=false
assert_contains "$notes69" 'Give these a host name.*Route/agentgateway-proxy-llm.*Route/control-plane-app-route' \
  "openshift, no domain: NOTES names the Routes without a domain"
assert_not_contains "$notes69" 'DNS records' "openshift, no domain: no record for a single-label host"

# The default domain is not the operator's: no record under it, in any mode, and
# a component with its own host keeps its record.
for mode in hybrid external saas; do
  render_notes "$notes69" --set global.deploymentMode="$mode" --set global.domain=neuraltrust.ai \
    --set agentgateway.ingress.mcp.host=mcp.platform.example.com
  assert_contains "$notes69" '1\. Set global.domain to a domain you own' "$mode, default domain: NOTES asks for a domain"
  assert_contains "$notes69" 'use the default, neuraltrust.ai.*Ingress/trustguard' "$mode, default domain: names the objects"
  assert_not_contains "$notes69" '\.neuraltrust\.ai +[A-Z][A-Za-z]+/' "$mode, default domain: no record under it"
  assert_contains "$notes69" '^     mcp\.platform\.example\.com +Ingress/agentgateway-mcp' "$mode, default domain: a host of its own keeps its record"
done
