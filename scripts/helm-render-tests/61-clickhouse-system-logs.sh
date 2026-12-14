#!/usr/bin/env bash
# Render scenario 61. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

# ---------------------------------------------------------------------------
# 61. In-cluster ClickHouse keeps its system log tables bounded.
#
# Without a TTL, system.query_log, system.metric_log and the rest grow until
# the volume is full. By default the chart gives every kept log a TTL, turns
# the noisiest logs off, and rolls the pod when that configuration changes (the
# config.d files are subPath mounts and never see ConfigMap updates). The chart
# runs nothing against the server: tables a change leaves behind are the
# operator's to drop.
blue "==> Scenario 61: in-cluster ClickHouse keeps its system log tables bounded"

CH_ARGS=(--set global.deploymentMode=external --set infrastructure.clickhouse.deploy=true)

out61="$TMP/scenario-ch-system-logs.yaml"
render_default "$out61" "${CH_ARGS[@]}"
cm61="$TMP/scenario-ch-system-logs-cm.yaml"
sts61="$TMP/scenario-ch-system-logs-sts.yaml"
document_named_kind "$out61" ConfigMap clickhouse-config "$cm61"
document_named_kind "$out61" StatefulSet clickhouse "$sts61"

assert_contains "$cm61" '^  system-logs\.xml: \|$' \
  "default: the ConfigMap carries system-logs.xml"
assert_contains "$cm61" '^        <ttl>event_date \+ INTERVAL 7 DAY DELETE</ttl>$' \
  "default: kept logs expire after 7 days"
assert_contains "$cm61" '^      <query_log>$' \
  "default: query_log is kept (the watchdog reads it)"
assert_occurrences "$cm61" '^      <(trace_log|text_log|opentelemetry_span_log|processors_profile_log|query_metric_log|query_thread_log) remove="1"/>$' 6 \
  "default: the six noisiest logs are turned off"
assert_not_contains "$cm61" '^      <trace_log>$' \
  "default: a disabled log gets no TTL entry"
assert_not_contains "$cm61" 'extra\.xml' \
  "default: no extra.xml without clickhouse.extraConfig"
assert_contains "$sts61" '^              mountPath: /etc/clickhouse-server/config\.d/system-logs\.xml$' \
  "default: system-logs.xml is mounted into config.d"
assert_contains "$sts61" '^        checksum/config: [0-9a-f]{64}$' \
  "default: the pod rolls when the server configuration changes"
assert_not_contains "$out61" 'system-logs-cleanup' \
  "default: the chart runs nothing against ClickHouse to drop tables"

# Opt-out: ClickHouse's own defaults, nothing new rendered.
out61off="$TMP/scenario-ch-system-logs-off.yaml"
render_default "$out61off" "${CH_ARGS[@]}" --set clickhouse.systemLogs.enabled=false
assert_not_contains "$out61off" 'system-logs\.xml|INTERVAL [0-9]+ DAY DELETE|remove="1"' \
  "enabled=false: no retention configuration"

# Custom retention and disabled list; extraConfig mounted last.
out61custom="$TMP/scenario-ch-system-logs-custom.yaml"
render_default "$out61custom" "${CH_ARGS[@]}" \
  --set clickhouse.systemLogs.ttlDays=30 \
  --set 'clickhouse.systemLogs.disabled={metric_log}' \
  --set-string 'clickhouse.extraConfig=<clickhouse><max_connections>512</max_connections></clickhouse>'
cm61c="$TMP/scenario-ch-system-logs-custom-cm.yaml"
document_named_kind "$out61custom" ConfigMap clickhouse-config "$cm61c"
assert_contains "$cm61c" 'INTERVAL 30 DAY DELETE' \
  "custom: ttlDays is honoured"
assert_occurrences "$cm61c" 'remove="1"' 1 \
  "custom: only the listed log is turned off"
assert_contains "$cm61c" '^      <trace_log>$' \
  "custom: a log no longer listed as disabled is kept with a TTL"
assert_contains "$cm61c" '^    <clickhouse><max_connections>512</max_connections></clickhouse>$' \
  "custom: extraConfig lands in the ConfigMap"
assert_contains "$out61custom" 'mountPath: /etc/clickhouse-server/config\.d/zz-extra\.xml$' \
  "custom: extraConfig is mounted after the chart's own config.d files"

assert_render_fails_with 'is not a system log table name' \
  "a disabled name that is not a log table fails the render" \
  "${CH_ARGS[@]}" --set 'clickhouse.systemLogs.disabled={query_log;DROP}'
assert_render_fails_with 'ttlDays must be a whole number' \
  "ttlDays below 1 fails the render" \
  "${CH_ARGS[@]}" --set clickhouse.systemLogs.ttlDays=0

# Managed ClickHouse: the chart configures nothing on a server it does not run.
out61ext="$TMP/scenario-ch-system-logs-managed.yaml"
render_default "$out61ext" "${CH_ARGS[@]}" --set infrastructure.clickhouse.deploy=false \
  --set global.clickhouse.host=ch.managed.example.com
assert_not_contains "$out61ext" 'system-logs\.xml' \
  "managed ClickHouse: no retention config"
