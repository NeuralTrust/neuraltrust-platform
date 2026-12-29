#!/usr/bin/env bash
# Render scenarios 65, 65b. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"

# The chart needs Kubernetes 1.23 (kubeVersion in Chart.yaml) and Helm 3.10
# (templates/checks/helm/minimum/version.yaml). Below either, the render must
# fail with a message that names the version, not a template error.

blue "==> Scenario 65: Kubernetes below kubeVersion is refused; a provider build at the minimum renders"
assert_render_fails_with 'chart requires kubeVersion: >=1.23.0-0' \
  "Kubernetes 1.22 is refused with the minimum named" --kube-version 1.22.17
out63="$TMP/kube-1.23-provider.yaml"
render_default "$out63" --kube-version v1.23.17-gke.1100
green "ok  - a provider build of Kubernetes 1.23 (v1.23.17-gke.1100) renders"

# Helm older than 3.10 cannot run in CI, and on it the subchart templates fail
# with an unrelated error before validate-values.yaml runs: Helm executes the
# deepest template paths first, ties in reverse lexical order. The check works
# only while it is the first template Helm executes, which is what this pins.
# On Helm 3.8.2 and 3.9.4 it fails with "this chart needs Helm 3.10.0 or later".
blue "==> Scenario 65b: the Helm version check is the first template Helm executes"
check="neuraltrust-platform/templates/checks/helm/minimum/version.yaml"
first="$(
  find . -type f \( -path './templates/*' -o -path './charts/*/templates/*' \) ! -name '_*' |
    sed 's|^\./|neuraltrust-platform/|' |
    awk '{ n = gsub("/", "/"); print n "\t" $0 }' |
    sort -t "$(printf '\t')" -k1,1nr -k2,2r |
    awk -F '\t' 'NR == 1 { print $2 }' # not head: it closes the pipe on sort, which pipefail reports
)"
if [[ "$first" != "$check" ]]; then
  red "FAIL: the Helm version check must be the first template Helm executes"
  red "  first is $first: move $check deeper, so old Helm reaches it before any other template"
  exit 1
fi
green "ok  - the Helm version check is the first template Helm executes"
