#!/usr/bin/env bash
# Render scenarios 71, 71b, 71c. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

# TrustGuard exits when it cannot reach Redis at start. On a fresh install it
# otherwise restarts until the chart's own Redis is ready.
redis_wait() {
  ruby -ryaml -e '
    YAML.load_stream(File.read(ARGV[0], encoding: "UTF-8")) do |d|
      next unless d.is_a?(Hash) && d["kind"] == "Deployment" && d.dig("metadata", "name") == ARGV[1]
      spec = d.dig("spec", "template", "spec")
      c = (spec["initContainers"] || []).find { |x| x["name"] == "wait-for-redis" }
      if c.nil?
        puts "none"
      else
        same = c["image"] == spec["containers"].first["image"] ? "own-image" : "other-image"
        puts "#{same} #{c["command"].last[/PORT="(\d+)"/, 1]}"
      end
    end
  ' "$1" "$2"
}

assert_redis_wait() {
  local file="$1" workload="$2" expected="$3" msg="$4" actual
  actual="$(redis_wait "$file" "$workload")"
  if [[ "$actual" == "$expected" ]]; then
    green "ok  - $msg"
  else
    red "FAIL: $msg"
    red "  $workload wait-for-redis expected: '$expected', actual: '$actual'"
    exit 1
  fi
}

blue "==> Scenario 71: TrustGuard waits for the chart's own Redis"
out71="$TMP/redis-wait-hybrid.yaml"
render_default "$out71"
assert_redis_wait "$out71" trustguard-data-plane "own-image 6379" "hybrid: the data plane waits"
out71e="$TMP/redis-wait-external.yaml"
render_default "$out71e" --set global.deploymentMode=external
for w in trustguard-control-plane trustguard-data-plane; do
  assert_redis_wait "$out71e" "$w" "own-image 6379" "external: $w waits"
done

blue "==> Scenario 71b: the wait dials the port TrustGuard dials"
out71b="$TMP/redis-wait-port.yaml"
render_default "$out71b" --set global.redis.port=6380 --set infrastructure.redis.port=6380
assert_redis_wait "$out71b" trustguard-data-plane "own-image 6380" "global.redis.port reaches the wait"

blue "==> Scenario 71c: a Redis elsewhere renders no wait"
no_wait() {
  local msg="$1" out="$TMP/redis-wait-none-$RANDOM.yaml"
  shift
  render_default "$out" "$@"
  assert_redis_wait "$out" trustguard-data-plane none "$msg"
}
no_wait "managed Redis" --set global.redis.deploy=false --set global.redis.host=redis.example.com --set-string global.redis.tls=true
no_wait "global.redis.host elsewhere" --set global.redis.host=redis.example.com
no_wait "an operator Secret names the host" --set global.redis.existingSecret.name=my-redis
no_wait "trustguard.redis.host elsewhere" --set global.deploymentMode=external --set trustguard.redis.host=redis.example.com
no_wait "REDIS_HOST in extraEnv" --set 'trustguard.dataPlane.extraEnv[0].name=REDIS_HOST' --set 'trustguard.dataPlane.extraEnv[0].value=redis.example.com'
