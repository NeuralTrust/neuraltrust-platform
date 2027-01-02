#!/usr/bin/env bash
# Render scenario 73. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

blue "==> Scenario 73: global.datastorePriorityClassName reaches the in-cluster datastores only"

# kind/name=class of every workload that sets a PriorityClass.
priority_classes() {
  yq 'select(.spec.template.spec.priorityClassName) | .kind + "/" + .metadata.name + "=" + .spec.template.spec.priorityClassName' "$1" \
    | sed '/^$/d;/^---$/d' | sort | paste -sd' ' -
}

assert_priority_classes() {
  local got
  got="$(priority_classes "$1")"
  if [[ "$got" != "$2" ]]; then
    red "FAIL: $3"
    red "  want: $2"
    red "  got:  $got"
    exit 1
  fi
  green "ok  - $3"
}

out73="$TMP/datastore-priority.yaml"
ARGS73=(--set global.deploymentMode=external --set infrastructure.clickhouse.deploy=true)

render_default "$out73" "${ARGS73[@]}"
assert_priority_classes "$out73" "" "unset: no workload sets a PriorityClass"

render_default "$out73" "${ARGS73[@]}" --set global.datastorePriorityClassName=datastores
assert_priority_classes "$out73" \
  "Deployment/control-plane-postgresql=datastores Deployment/redis=datastores StatefulSet/clickhouse=datastores" \
  "external: PostgreSQL, Redis and ClickHouse use it, and nothing else does"
