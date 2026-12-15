{{/*
True when TrustGuard templates should render.
Hybrid: global.products.trustguard must be true. External: on unless global.products.trustguard=false.
*/}}
{{- define "trustguard.enabled" -}}
{{- if eq (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustguard")) "true" -}}true{{- end -}}
{{- end }}

{{/*
Expand the name of the chart.
*/}}
{{- define "trustguard.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Fully qualified app name. Pinned via fullnameOverride to a stable name.
*/}}
{{- define "trustguard.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}

{{- define "trustguard.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "trustguard.labels" -}}
helm.sh/chart: {{ include "trustguard.chart" . }}
app.kubernetes.io/name: {{ include "trustguard.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: neuraltrust-platform
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels (immutable fields)
*/}}
{{- define "trustguard.selectorLabels" -}}
app.kubernetes.io/name: {{ include "trustguard.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Service account name
*/}}
{{- define "trustguard.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default "trustguard" .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Resolve the image reference, honoring global.imageRegistry (mirror support).
Usage: {{ include "trustguard.image" (dict "repository" .Values.image.repository "tag" .Values.image.tag "global" .Values.global) }}
*/}}
{{- define "trustguard.image" -}}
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
imagePullSecrets block. Priority: .Values.imagePullSecrets > global.imagePullSecrets.
Accepts a string or a list of strings/maps. Emits nothing when unset, "" or "none".

Delegates to the umbrella resolver (AUT-427). This body used to be one of nine
byte-identical copies, and every copy dropped the "none" check in the list branch
-- so global.imagePullSecrets: ["none"] rendered a phantom `- name: none` despite
the line above promising otherwise. Keep the wrapper: the name is what templates
call, and it keeps the value key local to this chart.
Usage: {{- include "trustguard.imagePullSecrets" . | nindent 6 }}
*/}}
{{- define "trustguard.imagePullSecrets" -}}
{{- include "neuraltrust-platform.subchart.imagePullSecrets" (dict "local" .Values.imagePullSecrets "global" .Values.global) -}}
{{- end }}

{{/*
AWS region for RDS IAM token minting. Subchart value wins, else the umbrella's
global.postgresql.awsRegion, so one setting covers every IAM-authenticated
service instead of being repeated per chart.
*/}}
{{- define "trustguard.awsRegion" -}}
{{- $global := default dict (default dict .Values.global).postgresql -}}
{{- (default dict .Values.database).awsRegion | default $global.awsRegion | default "" -}}
{{- end }}

{{/*
config-sync gRPC TLS: fixed secret name, mount path and verified server name.
The control plane's config-sync gRPC listener REQUIRES TLS (cert+key) whenever
APP_ENV is a deployed environment (prod/production/staging/stage); the data plane
verifies the listener against the generated CA using this DNS server name.
*/}}
{{- define "trustguard.configSyncTls.secretName" -}}
{{- $tls := (default dict .Values.configSync).grpcTls | default dict -}}
{{- if eq (include "trustguard.configSyncTls.generated" .) "true" -}}
{{- include "neuraltrust-platform.secretsGenerator.tlsName" (dict "id" "trustguard-configsync") -}}
{{- else -}}
{{- $tls.existingSecret | default "trustguard-configsync-tls" -}}
{{- end -}}
{{- end }}

{{/*
Whether the in-cluster secrets generator issues the config-sync keypair instead
of this chart rendering it: the chart would generate it here (active,
autoGenerate, no existingSecret). A published listener's CA is handed to other
clusters out of band (scripts/export-controlplane-ca.sh), which reads the
Secret by the same name either way; the generator reissues it only when the
names it covers change, as the rendered one was.
*/}}
{{- define "trustguard.configSyncTls.generated" -}}
{{- $tls := (default dict .Values.configSync).grpcTls | default dict -}}
{{- if and
  (eq (include "neuraltrust-platform.secretsGenerator.active" .) "true")
  (eq (include "trustguard.configSyncTls.active" .) "true")
  (eq (include "trustguard.configSyncTls.autoGenerate" .) "true")
  (not ($tls.existingSecret | default "")) -}}true{{- end -}}
{{- end }}

{{- define "trustguard.configSyncTls.mountPath" -}}/etc/trustguard/configsync-tls{{- end }}

{{- define "trustguard.configSyncTls.serverName" -}}
{{- printf "%s.%s.svc.cluster.local" .Values.controlPlane.name .Release.Namespace -}}
{{- end }}

{{/*
Whether the chart generates the keypair. Resolved through hasKey because sprig's
`default` treats boolean false as empty, so `autoGenerate | default true` would
read an explicit false back as true.
*/}}
{{- define "trustguard.configSyncTls.autoGenerate" -}}
{{- $tls := (default dict .Values.configSync).grpcTls | default dict -}}
{{- if hasKey $tls "autoGenerate" -}}
{{- if $tls.autoGenerate }}true{{- end -}}
{{- else -}}
true
{{- end -}}
{{- end }}

{{/*
Returns "true" (non-empty) when the config-sync gRPC listener must run with TLS:
v2 + external/full + a deployed APP_ENV. In that case the chart provisions a
server cert/key (auto-generated CA, or an operator-provided existingSecret).
*/}}
{{- define "trustguard.configSyncTls.active" -}}
{{- $isExternal := eq (include "neuraltrust-platform.isExternal" .) "true" -}}
{{- $appEnv := lower (trim (.Values.config.appEnv | default "")) -}}
{{- $deployed := has $appEnv (list "prod" "production" "staging" "stage") -}}
{{- $tls := (default dict .Values.configSync).grpcTls | default dict -}}
{{- $provisioned := or ($tls.existingSecret | default "") (eq (include "trustguard.configSyncTls.autoGenerate" .) "true") -}}
{{- if and $isExternal $deployed $provisioned }}true{{- end -}}
{{- end }}

{{/*
Env entries for datastore credentials the operator pre-created (AUT-411).

Hybrid takes both passwords wholesale from the shared `postgresql-secrets` /
`redis-secrets`, and IAM auth mints a token per connection, so neither case has a
static password to point at. Emits nothing unless an `existingSecret.name` is set.
*/}}
{{- define "trustguard.datastoreCredentialEnv" -}}
{{- $entries := list -}}
{{- if ne (include "neuraltrust-platform.isHybrid" .) "true" -}}
{{- if ne (include "neuraltrust-platform.postgres.iamAuth" (dict "ctx" . "database" .Values.database)) "true" -}}
{{- $db := include "neuraltrust-platform.datastore.credentialEnv" (dict "ref" (include "neuraltrust-platform.dbPasswordRef" (dict "ctx" . "db" .Values.database "key" "TRUSTGUARD_DB_PASSWORD") | fromYaml) "envName" "DB_PASSWORD") -}}
{{- if $db }}{{- $entries = append $entries $db }}{{- end -}}
{{- end -}}
{{- if not .Values.redis.iamAuth -}}
{{- $redis := include "neuraltrust-platform.datastore.credentialEnv" (dict "ref" (include "neuraltrust-platform.redis.passwordRef" (dict "ctx" . "redis" .Values.redis) | fromYaml) "envName" "REDIS_PASSWORD") -}}
{{- if $redis }}{{- $entries = append $entries $redis }}{{- end -}}
{{- end -}}
{{- end -}}
{{- join "\n" $entries -}}
{{- end }}

{{/*
"true" when TrustGuard authenticates to the firewall with this install's own
OAuth client (firewall.jwt or firewall.jwtExistingSecret.name) instead of a
shared firewall JWT_SECRET. Ignored while the operator runs the firewall, in
this release (global.firewall.deploy=true) or elsewhere (global.firewall.baseURL):
that firewall does not know the client, and prompts must not leave for the
hosted one the token names.
*/}}
{{- define "trustguard.firewallJwt.configured" -}}
{{- $fw := default dict .Values.firewall -}}
{{- if and (or $fw.jwt (default dict $fw.jwtExistingSecret).name) (not (include "neuraltrust-platform.firewall.baseURL" .)) -}}true{{- end -}}
{{- end }}

{{/*
FIREWALL_JWT env entry for an operator-managed Secret. An inline firewall.jwt
reaches the pod through trustguard-secrets (envFrom) instead. Fails the render
on an ambiguous or unstorable configuration.
*/}}
{{- define "trustguard.firewallJwtEnv" -}}
{{- $fw := default dict .Values.firewall -}}
{{- $es := default dict $fw.jwtExistingSecret -}}
{{- if and $fw.jwt $es.name -}}
{{- fail "trustguard.firewall: set jwt or jwtExistingSecret.name, not both" -}}
{{- end -}}
{{- if and $fw.jwt (not (and (include "neuraltrust-platform.autoGenerateSecrets" .) (not .Values.global.preserveExistingSecrets))) -}}
{{- fail "trustguard.firewall.jwt is stored in trustguard-secrets, which this chart only writes while global.autoGenerateSecrets=true and global.preserveExistingSecrets=false: put the FIREWALL_JWT in a Secret and set trustguard.firewall.jwtExistingSecret.name instead" -}}
{{- end -}}
{{- with $es.name }}
- name: FIREWALL_JWT
  valueFrom:
    secretKeyRef:
      name: {{ . | quote }}
      key: {{ $es.key | default "FIREWALL_JWT" | quote }}
{{- end -}}
{{- end }}

{{/*
The hosts TrustGate serves MCP on as config.trustgateMcpHosts sets them (a
comma-separated string or a list), as one comma-separated string; empty when
unset.
*/}}
{{- define "trustguard.trustgateMcpHosts" -}}
{{- $hosts := .Values.config.trustgateMcpHosts | default "" -}}
{{- if kindIs "slice" $hosts }}{{- $hosts = join "," $hosts }}{{- end -}}
{{- $hosts | toString | trim -}}
{{- end }}

{{/*
TRUSTGUARD_V2_TRUSTGATE_MCP_HOSTS for a release that installs TrustGate and
sets no config.trustgateMcpHosts: TrustGate's own MCP_BASE_DOMAIN, read from
agentgateway-env-vars when the pod starts. That is agentgateway.config.mcpBaseDomain
or its default mcp.<global.domain>, values this subchart cannot read itself.
Optional, so a missing ConfigMap leaves the setting unset instead of stopping
the pod. Nothing otherwise: an explicit value arrives through trustguard-env-vars,
and with none TrustGuard warns at start.
Takes (dict "ctx" . "skip" <extraEnv list>): a name the operator already sets in
the container's extraEnv is skipped, since a duplicate `name:` in one env list
fails `helm upgrade`.
*/}}
{{- define "trustguard.trustgateMcpHostsEnv" -}}
{{- $ctx := .ctx -}}
{{- $skip := list -}}
{{- range (default list .skip) }}{{- if .name }}{{- $skip = append $skip .name }}{{- end }}{{- end -}}
{{- $withTrustGate := eq (include "neuraltrust-platform.product.enabled" (dict "ctx" $ctx "product" "trustgate")) "true" -}}
{{- if and $withTrustGate (not (include "trustguard.trustgateMcpHosts" $ctx)) (not (has "TRUSTGUARD_V2_TRUSTGATE_MCP_HOSTS" $skip)) }}
- name: TRUSTGUARD_V2_TRUSTGATE_MCP_HOSTS
  valueFrom:
    configMapKeyRef:
      name: agentgateway-env-vars
      key: MCP_BASE_DOMAIN
      optional: true
{{- end }}
{{- end }}
