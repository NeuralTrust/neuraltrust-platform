#!/usr/bin/env bash
# Render scenario 66. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

# ---------------------------------------------------------------------------
# 66. global.storageClass reaches ClickHouse, PostgreSQL and the watchdog.
#
# These renders have no cluster, so they cover a new install and what Argo CD
# applies. That a live volume keeps its class depends on `lookup`, which only a
# real `helm upgrade` runs.
blue "==> Scenario 66: global.storageClass reaches every volume"

SC_ARGS=(--set global.deploymentMode=external --set infrastructure.clickhouse.deploy=true
  --set watchdog.enabled=true)
MARKER='neuraltrust\.ai/inherited-storage-class'

# assert_classes <render> <clickhouse> <postgresql> <watchdog> <message>
# "none" is a volume that leaves storageClassName out.
assert_classes() {
  local got want="clickhouse=$2 postgresql=$3 watchdog=$4"
  got="clickhouse=$(yq 'select(.kind == "StatefulSet" and .metadata.name == "clickhouse") | .spec.volumeClaimTemplates[0].spec.storageClassName // "none"' "$1")"
  got+=" postgresql=$(yq 'select(.kind == "PersistentVolumeClaim" and .metadata.name == "control-plane-postgresql-pvc") | .spec.storageClassName // "none"' "$1")"
  got+=" watchdog=$(yq 'select(.kind == "StatefulSet" and .metadata.name == "neuraltrust-watchdog") | .spec.volumeClaimTemplates[0].spec.storageClassName // "none"' "$1")"
  if [[ "$got" != "$want" ]]; then
    red "FAIL: $5"
    red "  want: $want"
    red "  got:  $got"
    exit 1
  fi
  green "ok  - $5"
}

out66="$TMP/scenario-sc.yaml"
render_default "$out66" "${SC_ARGS[@]}" --set global.storageClass=encrypted
assert_classes "$out66" encrypted encrypted encrypted "global only: the three volumes use it"
assert_contains "$out66" "$MARKER: \"true\"" "global only: the PostgreSQL PVC records that it inherited its class"

render_default "$out66" "${SC_ARGS[@]}" --set global.storageClass=encrypted \
  --set clickhouse.persistence.storageClass=ch --set global.postgresql.persistence.storageClass=pg \
  --set watchdog.persistence.storageClass=wd
assert_classes "$out66" ch pg wd "own keys: each wins over the global one"
assert_not_contains "$out66" "$MARKER" "own keys: no inherited marker"

render_default "$out66" "${SC_ARGS[@]}"
assert_classes "$out66" none none none "global unset: the cluster's default class, as before"
assert_not_contains "$out66" "$MARKER" "global unset: no inherited marker"

# The string form is what Flux valuesFrom and --set-string deliver.
render_default "$out66" "${SC_ARGS[@]}" --set global.storageClass=encrypted --set-string global.inheritStorageClass=false
assert_classes "$out66" none none none "inheritStorageClass false: the render of earlier charts"
assert_not_contains "$out66" "$MARKER" "inheritStorageClass false: no inherited marker"
render_default "$out66" "${SC_ARGS[@]}" --set global.storageClass=encrypted --set global.inheritStorageClass=false \
  --set clickhouse.persistence.storageClass=ch
assert_classes "$out66" ch none none "inheritStorageClass false: own keys still apply"

notes66="$TMP/scenario-sc-notes.txt"
render_notes "$notes66" "${SC_ARGS[@]}" --set global.storageClass=encrypted
assert_contains "$notes66" 'NeuralTrust Platform has been deployed' "new install: NOTES renders"
assert_not_contains "$notes66" 'keep the class they were created with' "new install: no volume to warn about"
