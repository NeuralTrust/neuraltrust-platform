{{- define "trustlens.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end }}

{{- define "trustlens.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name (include "trustlens.name" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end }}

{{- define "trustlens.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end }}

{{- define "trustlens.labels" -}}
helm.sh/chart: {{ include "trustlens.chart" . }}
{{ include "trustlens.selectorLabels" . }}
app.kubernetes.io/part-of: neuraltrust-platform
app.kubernetes.io/version: {{ include "trustlens.tag" . | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "trustlens.selectorLabels" -}}
app.kubernetes.io/name: {{ include "trustlens.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Rendered only in hybrid mode with global.products.trustlens true: the
Control Plane is NeuralTrust's, so external and saas installs never run it.
*/}}
{{- define "trustlens.enabled" -}}
{{- $products := default dict (default dict .Values.global).products -}}
{{- $global := default dict .Values.global -}}
{{- if and (eq ($global.deploymentMode | default "hybrid") "hybrid") (kindIs "bool" $products.trustlens) $products.trustlens -}}true{{- end -}}
{{- end }}

{{- define "trustlens.tag" -}}
{{- .Values.image.tag | default .Chart.AppVersion -}}
{{- end }}

{{- define "trustlens.image" -}}
{{- $repository := .Values.image.repository -}}
{{- $global := default dict .Values.global -}}
{{- if $global.imageRegistry -}}
{{- $repository = printf "%s/%s" (trimSuffix "/" $global.imageRegistry) (base $repository) -}}
{{- end -}}
{{- printf "%s:%s" $repository (include "trustlens.tag" .) -}}
{{- end }}

{{- define "trustlens.imagePullSecrets" -}}
{{- include "neuraltrust-platform.subchart.imagePullSecrets" (dict "local" .Values.imagePullSecrets "global" .Values.global) -}}
{{- end }}

{{- define "trustlens.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "trustlens.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end }}

{{- define "trustlens.sealingKeySecret" -}}
{{- .Values.sealingKey.secretName | default (printf "%s-sealing-key" (include "trustlens.fullname" .)) -}}
{{- end }}

{{- define "trustlens.envConfigMap" -}}
{{- printf "%s-env" (include "trustlens.fullname" .) -}}
{{- end }}

{{- define "trustlens.blobClaim" -}}
{{- .Values.blobStore.filesystem.existingClaim | default (printf "%s-blobs" (include "trustlens.fullname" .)) -}}
{{- end }}

{{/*
Fails the render on a missing required value, with what to set.
*/}}
{{- define "trustlens.validate" -}}
{{- if not .Values.configSync.endpoint -}}
{{- fail "trustlens.configSync.endpoint is required: the Control Plane's TrustLens config-sync URL." -}}
{{- end -}}
{{- if not (hasPrefix "https://" .Values.configSync.endpoint) -}}
{{- fail "trustlens.configSync.endpoint must be an https:// URL: the token travels on it." -}}
{{- end -}}
{{- if not .Values.configSync.existingSecret.name -}}
{{- fail "trustlens.configSync.existingSecret.name is required: a Secret with the config-sync token NeuralTrust issued and the snapshot cache key." -}}
{{- end -}}
{{- if not .Values.sensitivePostgres.existingSecret.name -}}
{{- fail "trustlens.sensitivePostgres.existingSecret.name is required: a Secret with the DSN of the Postgres TrustGate and TrustGuard write to." -}}
{{- end -}}
{{- if not .Values.operationalPostgres.existingSecret.name -}}
{{- fail "trustlens.operationalPostgres.existingSecret.name is required: a Secret with the DSN of an empty Postgres database for this Data Plane." -}}
{{- end -}}
{{- if not .Values.worker.collector.tlsSecretName -}}
{{- fail "trustlens.worker.collector.tlsSecretName is required: producers send their collector keys to the usage events endpoint over TLS." -}}
{{- end -}}
{{- if and .Values.files.enabled (not (has .Values.blobStore.driver (list "s3" "filesystem"))) -}}
{{- fail "trustlens.blobStore.driver must be s3 or filesystem." -}}
{{- end -}}
{{- if and .Values.files.enabled (eq .Values.blobStore.driver "s3") (not .Values.blobStore.s3.bucket) -}}
{{- fail "trustlens.blobStore.s3.bucket is required with the s3 driver." -}}
{{- end -}}
{{- end }}

{{/*
Environment both planes share, from the Secrets the operator owns.
*/}}
{{- define "trustlens.secretEnv" -}}
- name: CONFIG_SYNC_TOKEN
  valueFrom:
    secretKeyRef:
      name: {{ .Values.configSync.existingSecret.name | quote }}
      key: {{ .Values.configSync.existingSecret.tokenKey | quote }}
- name: CONFIG_SYNC_LKG_KEY
  valueFrom:
    secretKeyRef:
      name: {{ .Values.configSync.existingSecret.name | quote }}
      key: {{ .Values.configSync.existingSecret.lkgKey | quote }}
- name: SENSIBLE_PG_DSN
  valueFrom:
    secretKeyRef:
      name: {{ .Values.sensitivePostgres.existingSecret.name | quote }}
      key: {{ .Values.sensitivePostgres.existingSecret.key | quote }}
- name: DATA_PLANE_PG_DSN
  valueFrom:
    secretKeyRef:
      name: {{ .Values.operationalPostgres.existingSecret.name | quote }}
      key: {{ .Values.operationalPostgres.existingSecret.key | quote }}
{{- end }}

{{- define "trustlens.podSecurityContext" -}}
{{- if .Values.securityHardening }}
securityContext:
  runAsNonRoot: true
  runAsUser: 65532
  runAsGroup: 65532
  fsGroup: 65532
  seccompProfile:
    type: RuntimeDefault
{{- end }}
{{- end }}

{{- define "trustlens.containerSecurityContext" -}}
{{- if .Values.securityHardening }}
securityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: true
  capabilities:
    drop: ["ALL"]
{{- end }}
{{- end }}
