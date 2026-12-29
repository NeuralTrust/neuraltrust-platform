#!/usr/bin/env bash
# Render scenario 50. Run through scripts/test-helm-render.sh.

source "$(dirname "$0")/lib.sh"
suite_full || exit 0

# ---------------------------------------------------------------------------
# 50. global.customCaCert reaches the evaluation Jobs.
#
# data-plane-api creates the Jobs at runtime, so they get none of the
# Deployment's volumes or env. With only the Deployment trusting the CA, a
# TrustTest run against a target signed by a corporate CA fails certificate
# verification as soon as k8sJobs is on. The API is told which Secret to mount.
# ---------------------------------------------------------------------------
JOBS_ON=(--set data-plane-api.dataPlane.components.api.k8sJobs.enabled=true)
CA_ON=(--set global.customCaCert.enabled=true --set global.customCaCert.secretName=corporate-ca)

blue "==> Scenario 50: global.customCaCert reaches the evaluation Jobs"
out50="$TMP/scenario-50-jobs-ca.yaml"
render_default "$out50" "${JOBS_ON[@]}" "${CA_ON[@]}" --set global.customCaCert.key=bundle.pem
assert_env_value "$out50" data-plane-api api K8S_JOB_CUSTOM_CA_SECRET_NAME corporate-ca \
  "Jobs mount the customCaCert Secret"
assert_env_value "$out50" data-plane-api api K8S_JOB_CUSTOM_CA_SECRET_KEY bundle.pem \
  "Jobs read the configured key"
assert_env_value "$out50" data-plane-api api K8S_JOB_CUSTOM_CA_MOUNT_PATH /etc/ssl/certs/custom-ca.crt \
  "Jobs mount the CA where the API does"
assert_env_value "$out50" data-plane-api api SSL_CERT_FILE /etc/neuraltrust/ca-bundle/ca-bundle.crt \
  "the API itself still trusts the CA"

out50n="$TMP/scenario-50-jobs-no-ca.yaml"
render_default "$out50n" "${JOBS_ON[@]}"
assert_env_value "$out50n" data-plane-api api K8S_JOB_CUSTOM_CA_SECRET_NAME ABSENT \
  "no CA configured: Jobs are given none"

out50j="$TMP/scenario-50-ca-no-jobs.yaml"
render_default "$out50j" "${CA_ON[@]}"
assert_env_value "$out50j" data-plane-api api K8S_JOB_CUSTOM_CA_SECRET_NAME ABSENT \
  "k8sJobs off: no Job settings render"
