{{/*
Expand the name of the chart.
*/}}
{{- define "neuraltrust-watchdog.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Fully qualified app name.
*/}}
{{- define "neuraltrust-watchdog.fullname" -}}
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
{{- define "neuraltrust-watchdog.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{ include "neuraltrust-watchdog.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: neuraltrust-platform
{{- end }}

{{/*
Selector labels (immutable subset).
*/}}
{{- define "neuraltrust-watchdog.selectorLabels" -}}
app.kubernetes.io/name: {{ include "neuraltrust-watchdog.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
ServiceAccount name resolver.
*/}}
{{- define "neuraltrust-watchdog.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "neuraltrust-watchdog.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Resolved image reference. Honors umbrella global.imageRegistry if set.
*/}}
{{- define "neuraltrust-watchdog.image" -}}
{{- $tag := .Values.image.tag | default .Chart.AppVersion -}}
{{- $registryOverride := "" -}}
{{- if and .Values.global .Values.global.imageRegistry -}}
{{- $registryOverride = .Values.global.imageRegistry -}}
{{- end -}}
{{- $repo := .Values.image.repository -}}
{{- if $registryOverride -}}
{{- $defaultPrefix := "europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker" -}}
{{- if hasPrefix $registryOverride $repo -}}
{{- printf "%s:%s" $repo $tag -}}
{{- else if hasPrefix (printf "%s/" $defaultPrefix) $repo -}}
{{- $shortName := trimPrefix (printf "%s/" $defaultPrefix) $repo -}}
{{- printf "%s/%s:%s" $registryOverride $shortName $tag -}}
{{- else -}}
{{- printf "%s/%s:%s" $registryOverride $repo $tag -}}
{{- end -}}
{{- else -}}
{{- printf "%s:%s" $repo $tag -}}
{{- end -}}
{{- end }}

{{/*
Resolve secret name for the auth token.
*/}}
{{- define "neuraltrust-watchdog.authSecretName" -}}
{{- if .Values.server.authToken.existingSecret -}}
{{- .Values.server.authToken.existingSecret -}}
{{- else -}}
{{- printf "%s-auth" (include "neuraltrust-watchdog.fullname" .) -}}
{{- end -}}
{{- end }}

{{/*
Resolve secret name for the slack webhook.
*/}}
{{- define "neuraltrust-watchdog.slackSecretName" -}}
{{- if .Values.actions.slack.existingSecret -}}
{{- .Values.actions.slack.existingSecret -}}
{{- else -}}
{{- printf "%s-slack" (include "neuraltrust-watchdog.fullname" .) -}}
{{- end -}}
{{- end }}

{{/*
Namespace for platform-scoped check targets. Empty platformNamespace => release ns.
*/}}
{{- define "neuraltrust-watchdog.platformNamespace" -}}
{{- .Values.platformNamespace | default .Release.Namespace -}}
{{- end -}}

{{/*
Resolve empty namespace / namespaces / k8sNamespace on a check target to
platformNamespace. Explicit non-empty values are preserved (cross-namespace).
Usage: include "neuraltrust-watchdog.resolveCheck" (dict "check" $c "ctx" $)
*/}}
{{- define "neuraltrust-watchdog.resolveCheck" -}}
{{- $ctx := .ctx -}}
{{- $c := deepCopy .check -}}
{{- if $c.target -}}
{{- $target := deepCopy $c.target -}}
{{- $ns := include "neuraltrust-watchdog.platformNamespace" $ctx -}}
{{- if and (hasKey $target "namespace") (eq ($target.namespace | toString) "") -}}
{{- $_ := set $target "namespace" $ns -}}
{{- end -}}
{{- if hasKey $target "namespaces" -}}
{{- if eq (len (default (list) $target.namespaces)) 0 -}}
{{- $_ := set $target "namespaces" (list $ns) -}}
{{- end -}}
{{- end -}}
{{- $_ := set $c "target" $target -}}
{{- end -}}
{{- $c | toYaml -}}
{{- end -}}

{{/*
Optional egress proxy environment variables, only when umbrella
global.proxy.enabled is true.
*/}}
{{- define "neuraltrust-watchdog.proxyEnv" -}}
{{- include "neuraltrust-platform.proxy-env" . }}
{{- end }}
