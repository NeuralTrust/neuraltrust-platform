{{/*
Common labels
*/}}
{{- define "neuraltrust-data-plane.labels" -}}
helm.sh/chart: {{ include "neuraltrust-data-plane.chart" . }}
{{ include "neuraltrust-data-plane.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "neuraltrust-data-plane.selectorLabels" -}}
app.kubernetes.io/name: {{ include "neuraltrust-data-plane.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "neuraltrust-data-plane.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "neuraltrust-data-plane.name" -}}
{{- .Chart.Name | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Helper to construct image path with optional registry prefix
Usage: {{ include "data-plane.image" (dict "repository" .Values.dataPlane.components.api.image.repository "tag" .Values.dataPlane.components.api.image.tag "global" .Values.global) }}
*/}}
{{- define "data-plane.image" -}}
{{- $registry := "" }}
{{- $repository := .repository }}
{{- $tag := .tag }}
{{- $defaultRegistry := "europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker" }}
{{- if and .global .global.imageRegistry }}
  {{- $registry = .global.imageRegistry }}
{{- end }}
{{- if $registry }}
  {{- if hasPrefix $registry $repository }}
    {{- printf "%s:%s" $repository $tag }}
  {{- else if hasPrefix (printf "%s/" $defaultRegistry) $repository }}
    {{- $shortName := trimPrefix (printf "%s/" $defaultRegistry) $repository }}
    {{- printf "%s/%s:%s" $registry $shortName $tag }}
  {{- else }}
    {{- printf "%s/%s:%s" $registry $repository $tag }}
  {{- end }}
{{- else }}
  {{- printf "%s:%s" $repository $tag }}
{{- end }}
{{- end }}

{{/*
Resolve data-plane imagePullSecrets as an inlineable YAML block, in priority order:
  1. .Values.imagePullSecrets             (subchart root)
  2. .Values.dataPlane.imagePullSecrets   (component-tier override)
  3. global.imagePullSecrets
  4. "gcr-secret"
Delegates to the shared product-chart resolver, so "none" (at any level, or
global ["none"]) suppresses it for clusters that pull via IAM / Workload Identity.
An explicit "" at the component tier has always meant "no pull secret" here, so it
is passed on as "none" rather than falling through to the global list.
Usage:
  spec:
    {{- include "data-plane.imagePullSecrets" . | nindent 6 }}
*/}}
{{- define "data-plane.imagePullSecrets" -}}
{{- $args := dict "global" .Values.global -}}
{{- if .Values.imagePullSecrets -}}
  {{- $_ := set $args "local" .Values.imagePullSecrets -}}
{{- else if and .Values.dataPlane (hasKey .Values.dataPlane "imagePullSecrets") -}}
  {{- $v := .Values.dataPlane.imagePullSecrets -}}
  {{- $_ := set $args "local" (ternary "none" $v (empty $v)) -}}
{{- end -}}
{{- include "neuraltrust-platform.subchart.imagePullSecrets" $args -}}
{{- end }}

{{/*
The single pull secret NAME the API forwards to the Jobs it spawns
(K8S_JOB_IMAGE_PULL_SECRET): the first entry `data-plane.imagePullSecrets`
resolves, or empty when suppressed.
Usage: {{ include "data-plane.imagePullSecretName" . }}
*/}}
{{- define "data-plane.imagePullSecretName" -}}
{{- $block := include "data-plane.imagePullSecrets" . | fromYaml -}}
{{- with $block.imagePullSecrets -}}
{{- (first .).name -}}
{{- end -}}
{{- end }}

{{/*
Create the name of the service account to use for data-plane workloads.
*/}}
{{- define "data-plane.serviceAccountName" -}}
{{- $sa := default dict (default dict .Values.dataPlane).serviceAccount -}}
{{- if hasKey $sa "name" -}}
{{- default "data-plane" $sa.name -}}
{{- else -}}
data-plane
{{- end -}}
{{- end }}

{{/*
Helper that returns the resolved OTel collector endpoint for data-plane
components. Resolution order:
  1. global.observability.collector.endpoint (umbrella-wide override)
  2. dataPlane.components.<name>.config.otelExporterOtlpEndpoint
Falls back to the umbrella derivation when neither is set; empty only when
that derivation yields nothing (hybrid, or autoDiscover disabled), in which
case the caller skips the OTel ConfigMap and envFrom block.
Usage: {{ include "data-plane.otelEndpoint" (dict "component" "api" "context" .) }}
*/}}
{{- define "data-plane.otelEndpoint" -}}
{{- $ctx := .context -}}
{{- $component := .component -}}
{{- $endpoint := "" -}}
{{- if and $ctx.Values.dataPlane $ctx.Values.dataPlane.components -}}
  {{- $cmp := index $ctx.Values.dataPlane.components $component -}}
  {{- if and $cmp $cmp.config $cmp.config.otelExporterOtlpEndpoint -}}
    {{- $endpoint = $cmp.config.otelExporterOtlpEndpoint -}}
  {{- end -}}
{{- end -}}
{{- $globalObs := default dict (default dict $ctx.Values.global).observability -}}
{{- $globalColl := default dict $globalObs.collector -}}
{{- if $globalColl.endpoint -}}
  {{- $endpoint = $globalColl.endpoint -}}
{{- end -}}
{{- /* With neither override set, fall back to the umbrella derivation rather
       than returning empty, which would suppress the whole OTel path. */ -}}
{{- if not $endpoint -}}
  {{- $endpoint = include "neuraltrust-platform.observability.defaultOtlpEndpoint" $ctx -}}
{{- end -}}
{{- $endpoint -}}
{{- end }}

{{/*
Helper that emits the merged envFrom list for a data-plane component:
the OTel ConfigMap (when an endpoint is resolved) plus any per-component
extraEnvFrom items. Emits nothing when the list is empty.
Usage: {{- include "data-plane.envFrom" (dict "component" "api" "extraEnvFrom" .Values.dataPlane.components.api.extraEnvFrom "context" .) | nindent 8 }}
*/}}
{{- define "data-plane.envFrom" -}}
{{- $component := .component -}}
{{- $extra := .extraEnvFrom -}}
{{- $context := .context -}}
{{- $items := list -}}
{{- $endpoint := include "data-plane.otelEndpoint" (dict "component" $component "context" $context) -}}
{{- if $endpoint -}}
  {{- $items = append $items (dict "configMapRef" (dict "name" (printf "data-plane-%s-otel" $component))) -}}
{{- end -}}
{{- if $extra -}}
  {{- range $extra -}}
    {{- $items = append $items . -}}
  {{- end -}}
{{- end -}}
{{- if $items -}}
envFrom:
{{ toYaml $items }}
{{- end -}}
{{- end }}

{{/*
================================================================================
data-plane-api k8sJobs helpers
================================================================================
The data-plane-api process can spawn evaluation workloads as Kubernetes Jobs
instead of FastAPI background tasks. The helpers below resolve the k8sJobs
config block with safe defaults so the calling templates stay readable.
*/}}

{{/*
Returns "true" when data-plane-api k8sJobs is enabled, empty string otherwise.
Default: disabled (matches data-plane-api K8S_JOBS_ENABLED=false when unset).
Usage: {{- if eq (include "data-plane.api.k8sJobs.enabled" .) "true" }}
*/}}
{{/*
Egress guard settings for the API container, from dataPlane.components.api.egress.
Renders nothing at the defaults. A name the operator already sets in the API's
extraEnv is skipped, since a duplicate `name:` in one env list fails `helm
upgrade`. Evaluation Jobs get the same settings from the API itself.
*/}}
{{- define "data-plane.api.egressEnv" -}}
{{- $api := default dict ((.Values.dataPlane).components).api -}}
{{- $egress := default dict $api.egress -}}
{{- $skip := list -}}
{{- range (default list $api.extraEnv) }}{{- if .name }}{{- $skip = append $skip .name }}{{- end }}{{- end -}}
{{- if and (eq (toString $egress.allowPrivateNetworks) "true") (not (has "EGRESS_ALLOW_PRIVATE_NETWORKS" $skip)) }}
- name: EGRESS_ALLOW_PRIVATE_NETWORKS
  value: "true"
{{- end }}
{{- with $egress.allowedNetworks }}
{{- if not (has "EGRESS_ALLOWED_NETWORKS" $skip) }}
- name: EGRESS_ALLOWED_NETWORKS
  value: {{ join "," . | quote }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Red-teaming token settings for the API container. The service's shadow row
check looks each red-teaming token up at TARGET_TOKEN_INTROSPECTION_URL, and no
service this chart deploys serves that endpoint yet, so with the check on every
such token logs an "introspection-unconfigured" error. The check never rejects
a request, so turning it off changes no behaviour. A name the operator already
sets in the API's extraEnv is skipped, as with the egress settings: set
DATA_PLANE_RT_ROW_CHECK_SHADOW there to turn the check back on.
*/}}
{{- define "data-plane.api.redTeamingTokenEnv" -}}
{{- $api := default dict ((.Values.dataPlane).components).api -}}
{{- $skip := list -}}
{{- range (default list $api.extraEnv) }}{{- if .name }}{{- $skip = append $skip .name }}{{- end }}{{- end -}}
{{- if not (has "DATA_PLANE_RT_ROW_CHECK_SHADOW" $skip) }}
- name: DATA_PLANE_RT_ROW_CHECK_SHADOW
  value: "false"
{{- end }}
{{- end }}

{{- define "data-plane.api.k8sJobs.enabled" -}}
{{- $cfg := dict -}}
{{- if and .Values.dataPlane .Values.dataPlane.components .Values.dataPlane.components.api .Values.dataPlane.components.api.k8sJobs -}}
  {{- $cfg = .Values.dataPlane.components.api.k8sJobs -}}
{{- end -}}
{{- if hasKey $cfg "enabled" -}}
  {{- if $cfg.enabled -}}true{{- end -}}
{{- end -}}
{{- end }}

{{/*
Returns the namespace where Jobs are created. Empty value in values.yaml
falls back to the release namespace.
*/}}
{{- define "data-plane.api.k8sJobs.namespace" -}}
{{- $ns := .Release.Namespace -}}
{{- if and .Values.dataPlane .Values.dataPlane.components .Values.dataPlane.components.api .Values.dataPlane.components.api.k8sJobs .Values.dataPlane.components.api.k8sJobs.namespace -}}
  {{- $ns = .Values.dataPlane.components.api.k8sJobs.namespace -}}
{{- end -}}
{{- $ns -}}
{{- end }}

{{/*
Returns the image string used by Job pods. Falls back to the API image when
k8sJobs.jobImage.{repository,tag} is empty so a single image bump covers
both the API Deployment and its Jobs.
*/}}
{{- define "data-plane.api.k8sJobs.image" -}}
{{- $apiRepo := "europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/data-plane-api" -}}
{{- $apiTag := "v1.63.0" -}}
{{- if and .Values.dataPlane .Values.dataPlane.components .Values.dataPlane.components.api .Values.dataPlane.components.api.image -}}
  {{- if .Values.dataPlane.components.api.image.repository -}}{{- $apiRepo = .Values.dataPlane.components.api.image.repository -}}{{- end -}}
  {{- if .Values.dataPlane.components.api.image.tag -}}{{- $apiTag = .Values.dataPlane.components.api.image.tag -}}{{- end -}}
{{- end -}}
{{- $repo := $apiRepo -}}
{{- $tag := $apiTag -}}
{{- if and .Values.dataPlane .Values.dataPlane.components .Values.dataPlane.components.api .Values.dataPlane.components.api.k8sJobs .Values.dataPlane.components.api.k8sJobs.jobImage -}}
  {{- if .Values.dataPlane.components.api.k8sJobs.jobImage.repository -}}{{- $repo = .Values.dataPlane.components.api.k8sJobs.jobImage.repository -}}{{- end -}}
  {{- if .Values.dataPlane.components.api.k8sJobs.jobImage.tag -}}{{- $tag = .Values.dataPlane.components.api.k8sJobs.jobImage.tag -}}{{- end -}}
{{- end -}}
{{- include "data-plane.image" (dict "repository" $repo "tag" $tag "global" .Values.global) -}}
{{- end }}

{{/*
ClickHouse connection settings, as env entries. Configuration, not credentials,
so they are plain values resolved from values (global.clickhouse, then
dataPlane.components.clickhouse), like every other ClickHouse consumer; the
password comes from its own Secret. A bare service name (no dot) expands to the
in-cluster FQDN; a dotted host (an external endpoint or an already-qualified
FQDN) is used verbatim.
  (dict "ctx" . "keys" (list "CLICKHOUSE_HOST" "CLICKHOUSE_USER"))
*/}}
{{- define "data-plane.clickhouseEnv" -}}
{{- $ctx := .ctx -}}
{{- $chComp := default dict (default dict (default dict $ctx.Values.dataPlane).components).clickhouse -}}
{{- $ch := include "neuraltrust-platform.clickhouse.resolve" (dict "ctx" $ctx "local" $chComp "global" $ctx.Values.global) | fromYaml -}}
{{- $host := $ch.host -}}
{{- if not (contains "." $host) -}}{{- $host = printf "%s.%s.svc.cluster.local" $host $ctx.Release.Namespace -}}{{- end -}}
{{- $values := dict "CLICKHOUSE_HOST" $host "CLICKHOUSE_PORT" ($ch.httpPort | toString) "CLICKHOUSE_DATABASE" ($chComp.database | default "neuraltrust") "CLICKHOUSE_USER" $ch.user -}}
{{- range $k := .keys }}
- name: {{ $k }}
  value: {{ index $values $k | quote }}
{{- end }}
{{- end }}
