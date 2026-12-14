{{/*
Expand the name of the chart.
*/}}
{{- define "clickhouse.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "clickhouse.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "clickhouse.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{ include "clickhouse.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "clickhouse.selectorLabels" -}}
app.kubernetes.io/name: {{ include "clickhouse.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Backup: resolve ServiceAccount name.
Priority: .Values.backup.serviceAccount.name > auto-generated "<fullname>-backup"
*/}}
{{- define "clickhouse.backup.serviceAccountName" -}}
{{- if .Values.backup.serviceAccount.name }}
  {{- .Values.backup.serviceAccount.name }}
{{- else }}
  {{- printf "%s-backup" (include "clickhouse.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}

{{/*
Backup: resolve the Secret name that holds storage credentials.
Priority: existingSecret (per-storage-type) > auto-generated "<fullname>-backup-credentials"
*/}}
{{- define "clickhouse.backup.credentialsSecretName" -}}
{{- $type := .Values.backup.storage.type | default "s3" }}
{{- if eq $type "s3" }}
  {{- if .Values.backup.storage.s3.existingSecret }}
    {{- .Values.backup.storage.s3.existingSecret }}
  {{- else }}
    {{- printf "%s-backup-credentials" (include "clickhouse.fullname" .) | trunc 63 | trimSuffix "-" }}
  {{- end }}
{{- else if eq $type "azblob" }}
  {{- if .Values.backup.storage.azblob.existingSecret }}
    {{- .Values.backup.storage.azblob.existingSecret }}
  {{- else }}
    {{- printf "%s-backup-credentials" (include "clickhouse.fullname" .) | trunc 63 | trimSuffix "-" }}
  {{- end }}
{{- end }}
{{- end }}

{{/*
Backup: resolve the container image.
Defaults to the main ClickHouse image so no extra image pull is needed.
*/}}
{{- define "clickhouse.backup.image" -}}
{{- $repository := .Values.backup.image.repository | default .Values.image.repository }}
{{- $tag := .Values.backup.image.tag | default .Values.image.tag }}
{{- $registry := "" }}
{{- $defaultRegistry := "europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker" }}
{{- if and .Values.global .Values.global.imageRegistry }}
  {{- $registry = .Values.global.imageRegistry }}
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
Construct image path with optional global registry prefix.
*/}}
{{- define "clickhouse.image" -}}
{{- $registry := "" }}
{{- $repository := .Values.image.repository }}
{{- $tag := .Values.image.tag }}
{{- $defaultRegistry := "europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker" }}
{{- if and .Values.global .Values.global.imageRegistry }}
  {{- $registry = .Values.global.imageRegistry }}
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
Whether the in-cluster secrets generator owns the admin password (see the
umbrella's templates/_secrets_generator.tpl). An `auth.existingSecret` keeps it
the operator's. Consumers resolve the same answer through clickhouse.resolve.
*/}}
{{- define "clickhouse.password.generated" -}}
{{- if and (eq (include "neuraltrust-platform.clickhouse.generated" .) "true") (not .Values.auth.existingSecret) -}}true{{- end -}}
{{- end }}

{{/*
secretKeyRef body for the admin password the server and its backups use.
*/}}
{{- define "clickhouse.passwordRef" -}}
{{- if eq (include "clickhouse.password.generated" .ctx) "true" -}}
name: {{ include "neuraltrust-platform.secretsGenerator.name" .ctx }}
key: CLICKHOUSE_PASSWORD
{{- else if .quoteKey -}}
name: {{ if .ctx.Values.auth.existingSecret }}{{ .ctx.Values.auth.existingSecret }}{{ else }}{{ include "clickhouse.fullname" .ctx }}{{ end }}
key: {{ .ctx.Values.auth.existingSecretKey | default "admin-password" | quote }}
{{- else -}}
name: {{ include "clickhouse.fullname" .ctx }}
key: admin-password
{{- end -}}
{{- end }}

{{/*
System log tables the server creates with its default configuration
(clickhouse-server 26.10). Retention applies to these names only: setting a
<ttl> on a log the server does not define would create it. Review this list
when the image moves to a new major version.
*/}}
{{- define "clickhouse.systemLogs.known" -}}
{{- list "aggregated_zookeeper_log" "asynchronous_insert_log" "asynchronous_metric_log" "background_schedule_pool_log" "backup_log" "blob_storage_log" "crash_log" "delta_lake_metadata_log" "error_log" "iceberg_metadata_log" "metric_log" "opentelemetry_span_log" "part_log" "processors_profile_log" "query_log" "query_metric_log" "query_thread_log" "query_views_log" "s3queue_log" "text_log" "trace_log" "zookeeper_connection_log" | toJson -}}
{{- end }}

{{/*
"true" when the chart manages system log retention (clickhouse.systemLogs.enabled,
default on).
*/}}
{{- define "clickhouse.systemLogs.enabled" -}}
{{- $cfg := default dict .Values.systemLogs -}}
{{- if or (not (hasKey $cfg "enabled")) (eq (toString $cfg.enabled) "true") -}}true{{- end -}}
{{- end }}

{{/*
The disabled log names, validated: each becomes an XML element name in
config.d, so a typo would stop the server from starting.
*/}}
{{- define "clickhouse.systemLogs.disabled" -}}
{{- $cfg := default dict .Values.systemLogs -}}
{{- $out := list -}}
{{- range (default list $cfg.disabled) -}}
{{- $n := toString . -}}
{{- if not (regexMatch "^[a-z][a-z0-9_]*_log$" $n) -}}
{{- fail (printf "clickhouse.systemLogs.disabled: %q is not a system log table name (lowercase, ending in _log)" $n) -}}
{{- end -}}
{{- $out = append $out $n -}}
{{- end -}}
{{- $out | uniq | toJson -}}
{{- end }}

{{/*
config.d/system-logs.xml: every known log not disabled is kept for
systemLogs.ttlDays days; every disabled log is removed. Only <ttl> is set on a
kept log, because the server rejects <engine> together with <ttl> and keeps its
own partitioning and flush settings. When this content changes, the server
renames the old table to <name>_N on its next flush and keeps it, and it keeps
the table of a log that is turned off. The chart never drops tables: the
operator does (README-EXTERNAL.md).
*/}}
{{- define "clickhouse.systemLogs.xml" -}}
{{- $cfg := default dict .Values.systemLogs -}}
{{- $days := 7 -}}
{{- if hasKey $cfg "ttlDays" -}}
{{- $days = int $cfg.ttlDays -}}
{{- if ne (toString $days) (toString $cfg.ttlDays) -}}
{{- fail "clickhouse.systemLogs.ttlDays must be a whole number of days, 1 or more" -}}
{{- end -}}
{{- end -}}
{{- if lt $days 1 -}}
{{- fail "clickhouse.systemLogs.ttlDays must be a whole number of days, 1 or more" -}}
{{- end -}}
{{- $disabled := include "clickhouse.systemLogs.disabled" . | fromJsonArray -}}
<clickhouse>
{{- range (include "clickhouse.systemLogs.known" . | fromJsonArray) }}
{{- if not (has . $disabled) }}
  <{{ . }}>
    <ttl>event_date + INTERVAL {{ $days }} DAY DELETE</ttl>
  </{{ . }}>
{{- end }}
{{- end }}
{{- range $disabled }}
  <{{ . }} remove="1"/>
{{- end }}
</clickhouse>
{{- end }}
