#!/usr/bin/env bash
# Render scenarios 70, 70b, 70c. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

# ---------------------------------------------------------------------------
# 70. A custom CA is added to the public roots of the Python services.
#
# requests and httpx trust only the file REQUESTS_CA_BUNDLE / SSL_CERT_FILE name.
# With the custom CA alone there, data-plane-api refuses every publicly signed
# endpoint. An init container joins the image's roots and the CA into one file.
# ---------------------------------------------------------------------------
BUNDLE=/etc/neuraltrust/ca-bundle/ca-bundle.crt

# Every container whose Python CA variables name the bundle must mount it, after
# an init container of the same image wrote it.
check_bundle() {
  local file="$1" msg="$2"
  shift 2
  ruby -ryaml -e '
    file, bundle, *want = ARGV
    seen = []
    YAML.load_stream(File.read(file, encoding: "UTF-8")) do |d|
      spec = d.is_a?(Hash) && d.dig("spec", "template", "spec") or next
      name = d.dig("metadata", "name")
      inits = spec["initContainers"] || []
      all = inits + spec["containers"]
      users = all.select { |c| (c["env"] || []).any? { |e| e["value"] == bundle } }
      next if users.empty?
      seen << name
      first = inits.first
      abort "#{name}: ca-bundle is not the first init container" unless first && first["name"] == "ca-bundle"
      main = spec["containers"].first
      abort "#{name}: ca-bundle runs another image" unless first["image"] == main["image"]
      abort "#{name}: ca-bundle does not mount the custom CA" unless first["volumeMounts"].any? { |m| m["name"] == "custom-ca-cert" }
      user = ->(c) { (c["securityContext"] || {})["runAsUser"] }
      abort "#{name}: ca-bundle runs as another user" unless user.(first) == user.(main)
      abort "#{name}: ca-bundle root filesystem is writable" unless first.dig("securityContext", "readOnlyRootFilesystem") == true
      abort "#{name}: no ca-bundle volume" unless spec["volumes"].any? { |v| v["name"] == "ca-bundle" && v["emptyDir"] }
      users.each do |c|
        m = c["volumeMounts"].find { |x| x["name"] == "ca-bundle" }
        abort "#{name}/#{c["name"]}: bundle not mounted read-only" unless m && m["mountPath"] == File.dirname(bundle) && m["readOnly"]
        vars = c["env"].select { |e| %w[SSL_CERT_FILE REQUESTS_CA_BUNDLE].include?(e["name"]) }
        abort "#{name}/#{c["name"]}: #{vars}" unless vars.size == 2 && vars.all? { |e| e["value"] == bundle }
      end
    end
    abort "bundle users: #{seen.sort}, expected: #{want.sort}" unless seen.sort == want.sort
  ' "$file" "$BUNDLE" "$@" \
    && green "ok  - $msg" \
    || { red "FAIL: $msg"; exit 1; }
}

blue "==> Scenario 70: hybrid with controlPlane.caSecretName"
out70="$TMP/scenario-70-hybrid.yaml"
render_default "$out70" --set global.controlPlane.domain=ai.example.com \
  --set global.controlPlane.caSecretName=controlplane-ca
check_bundle "$out70" "data-plane-api and its schema runner trust the joined bundle" data-plane-api
assert_env_value "$out70" trustguard-data-plane data-plane SSL_CERT_FILE /etc/ssl/certs/custom-ca.crt \
  "Go services keep the custom CA file: they read the system directory too"

blue "==> Scenario 70b: external with global.customCaCert and the in-cluster Firewall"
out70b="$TMP/scenario-70b-external.yaml"
render_default "$out70b" --set global.deploymentMode=external --set global.firewall.deploy=true \
  --set global.customCaCert.enabled=true --set global.customCaCert.secretName=corporate-ca \
  --set firewall.firewall.workers.decision-model.enabled=true
workers=()
while IFS= read -r w; do workers+=("$w"); done < <(ruby -ryaml -e '
  YAML.load_stream(File.read(ARGV[0], encoding: "UTF-8")) do |d|
    next unless d.is_a?(Hash) && d["kind"] == "Deployment"
    puts d.dig("metadata", "name") if d.dig("spec", "template", "spec", "containers").any? { |c| c["image"].include?("/firewall-") }
  end' "$out70b")
[[ ${#workers[@]} -gt 2 ]] || { red "FAIL: the Firewall did not render"; exit 1; }
check_bundle "$out70b" "control-plane-api, data-plane-api and every Firewall pod trust the joined bundle" \
  control-plane-api data-plane-api "${workers[@]}"

blue "==> Scenario 70c: no custom CA"
out70c="$TMP/scenario-70c-none.yaml"
render_default "$out70c" --set global.deploymentMode=external --set global.firewall.deploy=true
if grep -q 'ca-bundle' "$out70c"; then
  red "FAIL: an install without a custom CA renders the bundle"
  exit 1
fi
green "ok  - without a custom CA nothing renders"
