{{/*
Expand the name of the chart.
*/}}
{{- define "neuraltrust-platform.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "neuraltrust-platform.fullname" -}}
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
Create chart name and version as used by the chart label.
*/}}
{{- define "neuraltrust-platform.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Resolve an image reference while honoring global.imageRegistry.
*/}}
{{- define "neuraltrust-platform.image" -}}
{{- $registry := "" -}}
{{- $repository := .repository -}}
{{- $tag := .tag -}}
{{- $defaultRegistry := "europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker" -}}
{{- if and .global .global.imageRegistry -}}
  {{- $registry = .global.imageRegistry -}}
{{- end -}}
{{- if $registry -}}
  {{- if hasPrefix $registry $repository -}}
    {{- printf "%s:%s" $repository $tag -}}
  {{- else if hasPrefix (printf "%s/" $defaultRegistry) $repository -}}
    {{- $shortName := trimPrefix (printf "%s/" $defaultRegistry) $repository -}}
    {{- printf "%s/%s:%s" $registry $shortName $tag -}}
  {{- else -}}
    {{- printf "%s/%s:%s" $registry $repository $tag -}}
  {{- end -}}
{{- else -}}
  {{- printf "%s:%s" $repository $tag -}}
{{- end -}}
{{- end -}}

{{/*
Common labels
*/}}
{{- define "neuraltrust-platform.labels" -}}
helm.sh/chart: {{ include "neuraltrust-platform.chart" . }}
{{ include "neuraltrust-platform.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "neuraltrust-platform.selectorLabels" -}}
app.kubernetes.io/name: {{ include "neuraltrust-platform.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
deploymentMode: hybrid (default) → data planes + DataAgent; hosted control planes.
external → control + data + in-cluster analytics; no DataAgent.
saas     → everything external renders, plus the pieces that let this cluster act
           as a control plane for data planes running somewhere else: DataBridge,
           the ClickStack ingest gateway, and DataCore in hybrid residency.

isExternal answers "does this release run the control plane in-cluster", which is
true of both external and saas, so every control-plane template keeps its single
gate. isSaas answers the narrower "does it also serve remote data planes" and is
what the three additions hang off. Read the pair as a superset, not as siblings:
saas without external would mean duplicating ~40 conditionals.
*/}}
{{- define "neuraltrust-platform.isExternal" -}}
{{- $global := default dict .Values.global }}
{{- if has ($global.deploymentMode | default "hybrid") (list "external" "saas") }}true{{- end }}
{{- end }}

{{- define "neuraltrust-platform.isSaas" -}}
{{- $global := default dict .Values.global }}
{{- if eq ($global.deploymentMode | default "hybrid") "saas" }}true{{- end }}
{{- end }}

{{- define "neuraltrust-platform.isHybrid" -}}
{{- $global := default dict .Values.global }}
{{- if has ($global.deploymentMode | default "hybrid") (list "hybrid" "dedicated") }}true{{- end }}
{{- end }}

{{/*
dedicated: one product data plane for a single instance, deployed into a cluster
that already runs its control plane, Redis and an OTLP collector (one release per
instance, usually created by a controller). It is wired like a hybrid data plane
(config-sync, opt-in products), which is why isHybrid is true for it, minus what
that cluster already provides: no DataAgent or egress collector (OTLP goes
straight to global.clickstack.endpoint), no Postgres (raw telemetry is always
remote), no data-plane-api, and an external Redis.
*/}}
{{- define "neuraltrust-platform.isDedicated" -}}
{{- $global := default dict .Values.global }}
{{- if eq ($global.deploymentMode | default "hybrid") "dedicated" }}true{{- end }}
{{- end }}

{{/*
Where hybrid raw telemetry is stored.

  local  (default) — TrustGate/TrustGuard persist raw payloads in Postgres.
  remote           — raw goes over OTLP with metadata; no local raw store.

Non-hybrid modes already ship raw over OTLP, so this reports "remote" there.
*/}}
{{- define "neuraltrust-platform.telemetry.raw" -}}
{{- if or (ne (include "neuraltrust-platform.isHybrid" .) "true") (eq (include "neuraltrust-platform.isDedicated" .) "true") -}}
remote
{{- else -}}
{{- $raw := ((default dict (default dict .Values.global).telemetry).raw | default "local") | toString | trim | lower -}}
{{- if not (has $raw (list "local" "remote")) -}}
{{- fail (printf "global.telemetry.raw must be \"local\" or \"remote\", got %q" $raw) -}}
{{- end -}}
{{- $raw -}}
{{- end -}}
{{- end }}

{{/*
Type token TrustGate / TrustGuard emit as TELEMETRY_EXPORTERS_RAW.
*/}}
{{- define "neuraltrust-platform.telemetry.rawExporter" -}}
{{- if eq (include "neuraltrust-platform.telemetry.raw" .) "local" -}}postgres{{- else -}}otlp{{- end -}}
{{- end }}

{{/*
Exporter lists for TELEMETRY_EXPORTERS_METADATA / _RAW.

Both products also accept a bare type token ("otlp") on each side, and both
build the two classes correctly from it — TrustGate prefixes the token with the
class, TrustGuard keys its exporter cache on the class. We still emit the
explicit metadata-otlp / raw-otlp JSON form: it is the shape RUN-1086's
telemetry.yaml used, it survives the token spelling being wrong (an unknown type
such as "oltp" stops TrustGuard booting rather than degrading), and the rendered
ConfigMap says which exporter serves which class without reading Go.

These env vars are the only exporter source — requires TrustGate v0.37.0+ /
TrustGuard v0.37.1+, which read them when no exporters file is present.
*/}}
{{- define "neuraltrust-platform.telemetry.metadataExporters" -}}
[{"name":"metadata-otlp","type":"otlp"}]
{{- end }}

{{- define "neuraltrust-platform.telemetry.rawExporters" -}}
{{- $type := include "neuraltrust-platform.telemetry.rawExporter" . -}}
{{- $retention := include "neuraltrust-platform.telemetry.rawRetention" . -}}
{{- if and (eq $type "postgres") $retention -}}
[{"name":{{ printf "raw-%s" $type | quote }},"type":{{ $type | quote }},"settings":{"retention":{{ $retention | quote }}}}]
{{- else -}}
[{"name":{{ printf "raw-%s" $type | quote }},"type":{{ $type | quote }}}]
{{- end -}}
{{- end }}

{{/*
How long TrustGate and TrustGuard keep raw records in the local Postgres store
(global.telemetry.raw=local), as the exporter's `retention` setting. Empty keeps
the services' default of 90 days and renders nothing. Whole hours ("2160h") or
"0" (keep every record): TrustGuard refuses a retention under one hour, so the
render rejects anything finer rather than letting the pod fail to start.
*/}}
{{- define "neuraltrust-platform.telemetry.rawRetention" -}}
{{- $telemetry := default dict (default dict .Values.global).telemetry -}}
{{- $retention := $telemetry.rawRetention | default "" | toString | trim -}}
{{- if $retention -}}
{{- if not (regexMatch "^(0|[1-9][0-9]*h)$" $retention) -}}
{{- fail (printf "global.telemetry.rawRetention must be whole hours such as \"2160h\" (90 days), or \"0\" to keep every record; got %q" $retention) -}}
{{- end -}}
{{- $retention -}}
{{- end -}}
{{- end }}

{{/*
True when this release needs a PostgreSQL instance (in-cluster or hosted).

Hybrid + raw=remote needs none unless data-plane-api is enabled on its
postgres backend. External/saas always keep the shared control-plane database.
*/}}
{{- define "neuraltrust-platform.postgresRequired" -}}
{{- if ne (include "neuraltrust-platform.isHybrid" .) "true" -}}
true
{{- else if eq (include "neuraltrust-platform.telemetry.raw" .) "local" -}}
true
{{- else if and (eq (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "dataPlane")) "true") (eq (include "neuraltrust-platform.dataPlaneApi.sqlBackend" .) "postgres") -}}
true
{{- end -}}
{{- end }}

{{/*
Which NeuralTrust SaaS region a hybrid install dials: "eu" (default) or "us".
deploymentMode picks the topology; saasRegion picks the SaaS behind it. Every
public NeuralTrust hostname derives from one domain so operators flip a single
value instead of config-sync, DataBridge and telemetry endpoints separately.

Rejects anything else — a typo must not silently keep sending Americas data to
the EU control plane. External mode never dials SaaS, so the value is inert
there.
*/}}
{{- define "neuraltrust-platform.saas.region" -}}
{{- $region := (default dict .Values.global).saasRegion | default "eu" | toString | trim | lower -}}
{{- if not (has $region (list "eu" "us")) -}}
{{- fail (printf "global.saasRegion must be \"eu\" or \"us\", got %q" $region) -}}
{{- end -}}
{{- $region -}}
{{- end }}

{{/*
DNS suffix every control-plane endpoint hangs off: DataBridge, ClickStack
telemetry and both config-sync channels.

Resolution order:
  1. global.controlPlane.domain when set (split-DNS / hybrid retarget)
  2. saas mode only: global.domain (same bare suffix as UI/API hosts — happy path)
  3. hybrid: regional NeuralTrust domain from saasRegion
  4. saas with neither domain: fail (never mint NeuralTrust hostnames)

One knob for all four endpoints on purpose: a data plane that reached DataBridge
on the customer's domain but still dialled NeuralTrust for config-sync would
half-work, and the half that broke would be silent.
*/}}
{{- define "neuraltrust-platform.saas.domain" -}}
{{- $global := default dict .Values.global -}}
{{- $cp := default dict $global.controlPlane -}}
{{- $custom := $cp.domain | default "" | toString | trim | lower -}}
{{- if not $custom -}}
  {{- /* Saas happy path: one domain for UI ALB hosts and hybrid dial names. */ -}}
  {{- if eq (include "neuraltrust-platform.isSaas" .) "true" -}}
    {{- $custom = $global.domain | default "" | toString | trim | lower -}}
  {{- end -}}
{{- end -}}
{{- if $custom -}}
{{- /* Callers build "databridge.%s" and "https://telemetry.%s" from this, so a
       scheme, port or path here produces a malformed endpoint that only fails
       once an agent tries to dial it. Reject the shapes people actually paste. */ -}}
{{- if or (contains "://" $custom) (contains "/" $custom) (contains ":" $custom) -}}
{{- fail (printf "control-plane domain must be a bare DNS suffix such as \"nt.example.com\" — no scheme, port or path (got %q). Set global.controlPlane.domain or global.domain. The chart derives databridge.<domain>:443, https://telemetry.<domain> and <product>-configsync.<domain>:443 from it." $custom) -}}
{{- end -}}
{{- if not (contains "." $custom) -}}
{{- fail (printf "control-plane domain must be a fully qualified DNS suffix such as \"nt.example.com\" (got %q): the endpoints derived from it are dialled from other clusters, where a single label does not resolve." $custom) -}}
{{- end -}}
{{- $custom -}}
{{- else if eq (include "neuraltrust-platform.isSaas" .) "true" -}}
{{- /* This install *is* the control plane, so the regional fallback below is
       never the right answer here: it would mint certificates and publish load
       balancers for NeuralTrust's own hostnames and point the operator's data
       planes at NeuralTrust SaaS. */ -}}
{{- fail "global.deploymentMode=saas requires a bare domain for hybrid dial names: set global.domain (UI + dial hosts, happy path) or global.controlPlane.domain (split-DNS override). Left empty, DataBridge, telemetry and both config-sync endpoints would fall back to NeuralTrust's hosted domain. Example: global.domain=platform.example.com (no scheme, port or path). A private DNS zone is fine." -}}
{{- else if eq (include "neuraltrust-platform.saas.region" .) "us" -}}
us.neuraltrust.ai
{{- else -}}
neuraltrust.ai
{{- end -}}
{{- end }}

{{/*
Regional DataBridge southbound host (TLS SNI) and dial address.
*/}}
{{- define "neuraltrust-platform.saas.databridgeHost" -}}
{{- printf "databridge.%s" (include "neuraltrust-platform.saas.domain" .) -}}
{{- end }}

{{- define "neuraltrust-platform.saas.databridgeAddr" -}}
{{- printf "%s:443" (include "neuraltrust-platform.saas.databridgeHost" .) -}}
{{- end }}

{{/*
Regional ClickStack ingest endpoint the DataAgent egress sidecar exports to.
*/}}
{{- define "neuraltrust-platform.saas.telemetryEndpoint" -}}
{{- printf "https://telemetry.%s" (include "neuraltrust-platform.saas.domain" .) -}}
{{- end }}

{{/*
Hybrid control-plane retarget helpers.

global.controlPlane.domain alone is enough when DNS for *.<domain> resolves.
When it does not (raw NLB hostnames, phase-1 internal LBs), set the dial-host
knobs and keep domain for SNI. global.controlPlane.caSecretName is the one-name
CA path that expands into the three legs' trust stores.

Mirrors dataplane-bundle CONTROL_PLANE_* so Docker and Helm hybrid installs
share the same operator model. Per-product values (dataagent.databridge.*,
*.configSync.*, global.clickstack.egress.*) always outrank these defaults.
*/}}

{{- /* Bare host:port. Accepts host, host:port, https://host, https://host:port/. */ -}}
{{- define "neuraltrust-platform.controlPlane.normalizeHostPort" -}}
{{- $raw := . | toString | trim -}}
{{- $raw = trimPrefix "https://" (trimPrefix "http://" $raw) -}}
{{- $raw = trimSuffix "/" $raw -}}
{{- if not $raw -}}
{{- else if contains ":" $raw -}}
{{- $raw -}}
{{- else -}}
{{- printf "%s:443" $raw -}}
{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.controlPlane.hostOf" -}}
{{- regexReplaceAll ":[0-9]+$" (. | toString | trim) "" -}}
{{- end }}

{{- /* Non-empty only when the operator set a custom domain (not saasRegion). */ -}}
{{- define "neuraltrust-platform.controlPlane.customDomain" -}}
{{- $cp := default dict (default dict .Values.global).controlPlane -}}
{{- $cp.domain | default "" | toString | trim | lower -}}
{{- end }}

{{/*
Secret name for the control-plane CA bundle.

Precedence: global.customCaCert.secretName (when customCaCert.enabled) →
global.controlPlane.caSecretName. One name is enough for hybrid remote installs
against a self-signed central plane.
*/}}
{{- define "neuraltrust-platform.controlPlane.caSecretName" -}}
{{- $cp := default dict (default dict .Values.global).controlPlane -}}
{{- $ca := default dict (default dict .Values.global).customCaCert -}}
{{- if and $ca.enabled ($ca.secretName | default "" | toString | trim) -}}
{{- $ca.secretName | toString | trim -}}
{{- else -}}
{{- $cp.caSecretName | default "" | toString | trim -}}
{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.controlPlane.caActive" -}}
{{- if ne (include "neuraltrust-platform.controlPlane.caSecretName" .) "" -}}true{{- end -}}
{{- end }}

{{- /* Path mounted into pods when a control-plane CA is active. */ -}}
{{- define "neuraltrust-platform.controlPlane.caPath" -}}
{{- if eq (include "neuraltrust-platform.controlPlane.caActive" .) "true" -}}
{{- include "neuraltrust-platform.customCaCert.path" . -}}
{{- end -}}
{{- end }}

{{/*
DataBridge dial address for a hybrid DataAgent.

Precedence: dataagent.databridge.addr → global.controlPlane.databridgeAddr →
databridge.<saas.domain>:443.
*/}}
{{- define "neuraltrust-platform.controlPlane.databridgeAddr" -}}
{{- $cp := default dict (default dict .Values.global).controlPlane -}}
{{- $db := default dict .Values.databridge -}}
{{- $explicit := $db.addr | default "" | toString | trim -}}
{{- if $explicit -}}
{{- include "neuraltrust-platform.controlPlane.normalizeHostPort" $explicit -}}
{{- else if ($cp.databridgeAddr | default "" | toString | trim) -}}
{{- include "neuraltrust-platform.controlPlane.normalizeHostPort" $cp.databridgeAddr -}}
{{- else -}}
{{- include "neuraltrust-platform.saas.databridgeAddr" . -}}
{{- end -}}
{{- end }}

{{/*
DataBridge TLS SNI. When dialling a raw LB against a custom control-plane
domain, pin SNI to databridge.<domain> so the chart-minted cert still verifies.
*/}}
{{- define "neuraltrust-platform.controlPlane.databridgeServerName" -}}
{{- $db := default dict .Values.databridge -}}
{{- $explicit := $db.serverName | default "" | toString | trim -}}
{{- if $explicit -}}
{{- $explicit -}}
{{- else -}}
{{- $addr := include "neuraltrust-platform.controlPlane.databridgeAddr" . -}}
{{- $dialHost := include "neuraltrust-platform.controlPlane.hostOf" $addr -}}
{{- $certHost := include "neuraltrust-platform.saas.databridgeHost" . -}}
{{- $custom := include "neuraltrust-platform.controlPlane.customDomain" . -}}
{{- if and $custom (ne $dialHost $certHost) -}}
{{- $certHost -}}
{{- else -}}
{{- $dialHost -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
DataAgent TLS_CA_FILE. Product tlsCa wins; else the shared control-plane CA path.
*/}}
{{- define "neuraltrust-platform.controlPlane.databridgeTlsCa" -}}
{{- $db := default dict .Values.databridge -}}
{{- $explicit := $db.tlsCa | default "" | toString | trim -}}
{{- if $explicit -}}
{{- $explicit -}}
{{- else -}}
{{- include "neuraltrust-platform.controlPlane.caPath" . -}}
{{- end -}}
{{- end }}

{{/*
Config-sync gRPC dial address for a hybrid product data plane.

Precedence: <product>.configSync.endpoint → global.controlPlane.configSyncAddr
(single product only; two or more products fail the render) →
<product>-configsync.<domain>:443.
Usage: {{ include "…configSyncAddr" (dict "ctx" . "product" "agentgateway") }}
*/}}
{{- define "neuraltrust-platform.controlPlane.configSyncAddr" -}}
{{- $ctx := .ctx -}}
{{- $product := .product -}}
{{- $cs := default dict $ctx.Values.configSync -}}
{{- $cp := default dict (default dict $ctx.Values.global).controlPlane -}}
{{- $explicit := $cs.endpoint | default "" | toString | trim -}}
{{- if $explicit -}}
{{- include "neuraltrust-platform.controlPlane.normalizeHostPort" $explicit -}}
{{- else if ($cp.configSyncAddr | default "" | toString | trim) -}}
{{- include "neuraltrust-platform.controlPlane.normalizeHostPort" $cp.configSyncAddr -}}
{{- else -}}
{{- printf "%s:443" (include "neuraltrust-platform.configSync.publicHost" (dict "ctx" $ctx "product" $product)) -}}
{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.controlPlane.configSyncServerName" -}}
{{- $ctx := .ctx -}}
{{- $product := .product -}}
{{- $cs := default dict $ctx.Values.configSync -}}
{{- $explicit := $cs.serverName | default "" | toString | trim -}}
{{- if $explicit -}}
{{- $explicit -}}
{{- else -}}
{{- $addr := include "neuraltrust-platform.controlPlane.configSyncAddr" (dict "ctx" $ctx "product" $product) -}}
{{- $dialHost := include "neuraltrust-platform.controlPlane.hostOf" $addr -}}
{{- $certHost := include "neuraltrust-platform.configSync.publicHost" (dict "ctx" $ctx "product" $product) -}}
{{- $custom := include "neuraltrust-platform.controlPlane.customDomain" $ctx -}}
{{- if and $custom (ne $dialHost $certHost) -}}
{{- $certHost -}}
{{- else -}}
{{- $dialHost -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
Usage: {{ include "…configSyncTlsCa" $ctx }}  (root context, not dict).
*/}}
{{- define "neuraltrust-platform.controlPlane.configSyncTlsCa" -}}
{{- $cs := default dict .Values.configSync -}}
{{- $explicit := $cs.tlsCa | default "" | toString | trim -}}
{{- if $explicit -}}
{{- $explicit -}}
{{- else -}}
{{- include "neuraltrust-platform.controlPlane.caPath" . -}}
{{- end -}}
{{- end }}

{{/*
In-cluster base URL of DataCore, and the OIDC issuer for telemetry tokens.

Defined once here because three parties must agree on the exact string: DataCore
advertises it as `iss` (TELEMETRY_JWT_ISSUER_URL), the ClickStack ingest gateway
discovers JWKS at <url>/.well-known/openid-configuration, and the gateway then
rejects any token whose `iss` is not character-for-character what it discovered.
A trailing slash or a different spelling of the same Service is enough to reject
every batch, so neither side derives its own.

The DataCore subchart pins fullnameOverride to "datacore", and its Service
listens on :80, so no port appears here.
*/}}
{{- define "neuraltrust-platform.datacore.internalUrl" -}}
{{- printf "http://datacore.%s.svc.cluster.local" .Release.Namespace -}}
{{- end }}

{{/*
Northbound DataBridge address DataCore dials to reach data planes in other
clusters. Cluster-internal, so no TLS.
*/}}
{{- define "neuraltrust-platform.databridge.northboundAddr" -}}
{{- printf "databridge-northbound.%s.svc.cluster.local:50051" .Release.Namespace -}}
{{- end }}

{{/*
Check if the current platform is OpenShift.
Returns "true" (non-empty) if OpenShift, empty string otherwise.
Usage: {{- if include "neuraltrust-platform.isOpenshift" . }}
*/}}
{{- define "neuraltrust-platform.isOpenshift" -}}
{{- $global := default dict .Values.global }}
{{- if or (eq ($global.platform | default "") "openshift") $global.openshift }}true{{- end }}
{{- end }}

{{/*
Unified accessors for the v2 subchart value namespaces. In chart 2.2 the
values roots are unprefixed (control-plane-api, control-plane-app,
data-plane-api, firewall, watchdog). These helpers return a YAML-encoded dict
consumed via `| fromYaml`, letting callers use the historical helper names
without every template being rewritten.
*/}}
{{- define "neuraltrust-platform.controlPlaneValues" -}}
{{- $api := default dict (index .Values "control-plane-api") -}}
{{- $app := default dict (index .Values "control-plane-app") -}}
{{- /* Deep-merge API + App so consumers see one combined `controlPlane` view. */ -}}
{{- $merged := deepCopy $api -}}
{{- if $app -}}{{- $merged = mergeOverwrite $merged (deepCopy $app) -}}{{- end -}}
{{- $merged | toYaml -}}
{{- end -}}

{{- define "neuraltrust-platform.dataPlaneValues" -}}
{{- default dict (index .Values "data-plane-api") | toYaml -}}
{{- end -}}

{{- define "neuraltrust-platform.firewallValues" -}}
{{- default dict .Values.firewall | toYaml -}}
{{- end -}}

{{- define "neuraltrust-platform.watchdogValues" -}}
{{- default dict .Values.watchdog | toYaml -}}
{{- end -}}

{{/*
Resolve the ClickHouse connection for one consumer (AUT-636).

Replaces four helpers that read `.Values.infrastructure.clickhouse.external.*`
and had **zero callers** — they were correct and completely dead, which is
precisely why the external path looked wired up while three of the four consumers
still dialled the in-cluster Service that `deploy: false` never renders.

The mechanism had to change, not just the call sites. `.Values.infrastructure` is
an umbrella key and a subchart cannot see it; only `.Values.global` crosses that
boundary, and a template cannot write to `global` either. So the operator-facing
contract moved to `global.clickhouse`, which is where `global.postgresql` and
`global.redis` already live — and why those two work while this did not.

Resolution, per field: an explicit local value wins, then `global.clickhouse`,
then the in-cluster default. That ordering only works because the consumer pins
were emptied in values.yaml; a pin of "clickhouse" is indistinguishable from an
operator setting it, so `global` could never win. Same pattern as the AUT-390
pull-secret helpers: the fallback lives here, not in values.

Deliberately NOT resolved here: `database` and `otelDatabase`. The chart splits
event tables (`default`) from the OTLP landing DB (`otel`) on purpose, so a single
global database key would collapse a distinction the pipeline depends on.

Returns a YAML dict — pipe through fromYaml:

  {{- $ch := include "neuraltrust-platform.clickhouse.resolve" (dict "ctx" $ "local" .Values.clickhouse "global" .Values.global) | fromYaml }}
  {{ printf "%s:%v" $ch.host $ch.nativePort }}
*/}}
{{- define "neuraltrust-platform.clickhouse.resolve" -}}
{{- $local := default dict .local -}}
{{- $gch := default dict (default dict .global).clickhouse -}}
{{- $host := $local.host | default $gch.host | default "clickhouse" -}}
{{- $httpPort := $local.port | default $gch.httpPort | default "8123" -}}
{{- $nativePort := $local.nativePort | default $gch.nativePort | default 9000 -}}
{{- $user := $local.user | default $local.username | default $gch.user | default "neuraltrust" -}}
{{- /* tls is true or false, as a YAML boolean or the string "true" / "false"
       (the Redis and PostgreSQL TLS keys are strings, so "true" is the natural
       spelling, and it used to leave TLS off). `default` cannot tell an explicit
       false from unset, so the first key that is set wins: nil and "" are unset,
       anything else is a render error rather than a silent false. */ -}}
{{- $tls := false -}}
{{- $set := false -}}
{{- range $v := list $local.tls $local.secure $gch.tls -}}
{{- if not $set -}}
{{- if kindIs "bool" $v -}}
{{- $tls = $v -}}{{- $set = true -}}
{{- else if and (kindIs "string" $v) (ne (trim $v) "") -}}
{{- $s := lower (trim $v) -}}
{{- if eq $s "true" -}}{{- $tls = true -}}{{- $set = true -}}
{{- else if eq $s "false" -}}{{- $tls = false -}}{{- $set = true -}}
{{- else -}}{{- fail (printf "global.clickhouse.tls (or a service's clickhouse.tls / clickhouse.secure) must be true or false, got %q" $v) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $localSecret := default dict $local.existingSecret -}}
{{- $globalSecret := default dict $gch.existingSecret -}}
{{- $defaultName := "clickhouse" -}}
{{- $defaultKey := "admin-password" -}}
{{- if and (not $local.host) (eq (include "neuraltrust-platform.clickhouse.generated" .ctx) "true") -}}
  {{- $defaultName = include "neuraltrust-platform.secretsGenerator.name" . -}}
  {{- $defaultKey = "CLICKHOUSE_PASSWORD" -}}
{{- end -}}
{{- $secretName := $localSecret.name | default $globalSecret.name | default $defaultName -}}
{{- $secretKey := $localSecret.key | default $globalSecret.key | default $defaultKey -}}
host: {{ $host | quote }}
httpPort: {{ $httpPort | quote }}
nativePort: {{ $nativePort | quote }}
user: {{ $user | quote }}
tls: {{ $tls }}
secretName: {{ $secretName | quote }}
secretKey: {{ $secretKey | quote }}
{{- end }}

{{/*
In-cluster PostgreSQL deploy gate.
Returns "true" when global.postgresql.deploy is true AND this topology
still needs Postgres (see postgresRequired). raw=remote hybrid with no
data-plane-api skips the instance even if deploy is left at its default.
*/}}
{{- define "neuraltrust-platform.postgresql.deploy" -}}
{{- if eq (include "neuraltrust-platform.postgresRequired" .) "true" -}}
{{- $pg := default dict (default dict .Values.global).postgresql -}}
{{- $deploy := true -}}
{{- if hasKey $pg "deploy" -}}{{- $deploy = $pg.deploy -}}{{- end -}}
{{- if $deploy -}}true{{- end -}}
{{- end -}}
{{- end -}}

{{- define "neuraltrust-platform.postgresql.inClusterDeploy" -}}
{{- include "neuraltrust-platform.postgresql.deploy" . -}}
{{- end -}}

{{/*
Gate for the bootstrap Job that creates the platform's roles and databases on the
chart's own PostgreSQL (see templates/postgresql/bootstrap-job.yaml).

Requires all of:
  - `deploy` is on, so the chart is running the instance itself
  - `host` is empty, so nobody has pointed the platform at another instance. With
    a host set the Job would have a managed endpoint within reach, and creating
    roles on a customer's instance is not ours to do
  - password auth. IAM means a managed instance mints tokens instead
  - `bootstrapJob.enabled` has not been turned off
*/}}
{{- define "neuraltrust-platform.postgresql.bootstrapJob.enabled" -}}
{{- $pg := default dict (default dict .Values.global).postgresql -}}
{{- $job := default dict $pg.bootstrapJob -}}
{{- $on := true -}}
{{- if hasKey $job "enabled" -}}{{- $on = $job.enabled -}}{{- end -}}
{{- $host := "" -}}
{{- if $pg.host -}}{{- $host = $pg.host | toString -}}{{- end -}}
{{- if and $on (include "neuraltrust-platform.postgresql.deploy" .) (eq $host "") (ne ($pg.authMode | default "password" | toString) "iam") -}}true{{- end -}}
{{- end -}}

{{/*
The current value of one key of a Secret in the release namespace, as stored
(base64), or "" when the Secret or key is absent or there is no cluster to ask
(`helm template`). The bootstrap Job hashes it into its name, so a password the
operator rotates in their own Secret runs the Job again on the next apply.
Usage: {{ include "neuraltrust-platform.postgresql.bootstrapJob.secretValue" (dict "ctx" . "name" "my-secret" "key" "password") }}
*/}}
{{- define "neuraltrust-platform.postgresql.bootstrapJob.secretValue" -}}
{{- if .name -}}
{{- $s := lookup "v1" "Secret" .ctx.Release.Namespace .name -}}
{{- if $s -}}{{- index (default dict $s.data) .key | default "" -}}{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Every service that owns a role on the platform's PostgreSQL, for the bootstrap Job
(which creates them) and the in-cluster instance's password realign (which keeps
their passwords equal to the Secrets the services read). The two telemetry
writers resolve their role through the same mode-aware helpers as their env
ConfigMaps, so neither can disagree with what the pod dials. `defaultKey` is the
key read from the chart's own Secret; an `existingSecret` (AUT-411), or the
generated Secret, redirects both name and key.

Skipped: a service not deployed; one on IAM auth, with no password to set; one
sharing the bootstrap role, which the image itself created (every hybrid service
resolves to exactly that). Returns YAML {services: [...]}.
*/}}
{{- define "neuraltrust-platform.postgresql.serviceRoles" -}}
{{- $isExternal := eq (include "neuraltrust-platform.isExternal" .) "true" -}}
{{- $adminRole := include "neuraltrust-platform.v2.hybridPg.user" . -}}
{{- /* `default` cannot read these: it treats an explicit false as absent. */}}
{{- $aeEnabled := true }}
{{- if hasKey (default dict .Values.alertengine) "enabled" }}{{- $aeEnabled = (default dict .Values.alertengine).enabled }}{{- end }}
{{- $candidates := list
  (dict "key" "agentgateway" "gate" (eq (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustgate")) "true") "writer" true "secret" "agentgateway-secrets" "defaultKey" "DB_PASSWORD")
  (dict "key" "trustguard" "gate" (eq (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustguard")) "true") "writer" true "secret" "trustguard-secrets" "defaultKey" "DB_PASSWORD")
  (dict "key" "alertengine" "gate" (and $isExternal $aeEnabled) "secret" "alertengine-secrets" "defaultKey" "DB_PASSWORD")
  (dict "key" "datacore" "gate" $isExternal "secret" "datacore-secrets" "defaultKey" "POSTGRES_PASSWORD")
}}
{{- $services := list }}
{{- range $c := $candidates }}
  {{- $vals := default dict (index $.Values $c.key) }}
  {{- $db := default dict $vals.database }}
  {{- $role := "" }}
  {{- $name := "" }}
  {{- if $c.writer }}
    {{- $role = include "neuraltrust-platform.v2.writerUser" (dict "ctx" $ "explicit" $db.user "default" $c.key) }}
    {{- $name = include "neuraltrust-platform.v2.dbName" (dict "ctx" $ "explicit" $db.name "external" $c.key) }}
  {{- else }}
    {{- $role = $db.user | default $c.key }}
    {{- $name = $db.name | default $c.key }}
  {{- end }}
  {{- $ref := include "neuraltrust-platform.dbPasswordRef" (dict "ctx" $ "db" $db "key" (printf "%s_DB_PASSWORD" (upper $c.key))) | fromYaml }}
  {{- $iam := eq (include "neuraltrust-platform.postgres.iamAuth" (dict "ctx" $ "database" $db)) "true" }}
  {{- if and $c.gate (not $iam) (ne $role $adminRole) }}
    {{- $services = append $services (dict
      "key" $c.key
      "role" $role
      "db" $name
      "env" (printf "%s_DB_PASSWORD" (upper $c.key))
      "secret" ($ref.name | default $c.secret)
      "secretKey" ($ref.key | default $c.defaultKey)
      "refName" ($ref.name | default "")
      "pinned" ($db.password | default "" | toString)
    ) }}
  {{- end }}
{{- end }}
{{- toYaml (dict "services" $services) }}
{{- end }}

{{/*
Gate for the opt-in bootstrap of a PostgreSQL the chart does not run
(templates/postgresql/bootstrap-job.yaml, managed mode).

Requires all of:
  - `managedBootstrap.enabled`, which defaults off
  - the topology needs PostgreSQL at all
  - the chart is not running it: `deploy` is off, or `host` names another
    instance (the in-cluster Job covers the chart's own)
  - password auth; IAM and Entra principals are created by cloud tooling
validate-values.yaml fails the render for an enabled bootstrap that cannot run.
*/}}
{{- define "neuraltrust-platform.postgresql.managedBootstrap.enabled" -}}
{{- $pg := default dict (default dict .Values.global).postgresql -}}
{{- $mb := default dict $pg.managedBootstrap -}}
{{- $host := "" -}}
{{- if $pg.host -}}{{- $host = $pg.host | toString -}}{{- end -}}
{{- $inCluster := and (include "neuraltrust-platform.postgresql.deploy" .) (eq $host "") -}}
{{- if and $mb.enabled (eq (include "neuraltrust-platform.postgresRequired" .) "true") (not $inCluster) (ne ($pg.authMode | default "password" | toString) "iam") -}}true{{- end -}}
{{- end -}}

{{/*
Gate for the schema preflight hook (templates/postgresql/schema-preflight-job.yaml):
a pre-install/pre-upgrade Job that checks, before any workload is replaced, that
the console's and TrustGuard's roles can create the schema their migrations
create, on a PostgreSQL the operator provisioned.

Requires all of:
  - deploymentMode external. Hybrid runs neither service; saas is not a
    customer-provisioned database
  - the chart is not running PostgreSQL: `deploy` is off, or `host` names
    another instance. The in-cluster bootstrap Job makes each role own its
    database there
  - `managedBootstrap` is off: that Job makes each role own the database it
    creates
  - `schemaPreflight.enabled` allows this release:
      auto   (default) a first install, and `helm template`, which is what
             Argo CD and Flux's source rendering run. A `helm upgrade` renders no
             Job, so a release already running is not given a new hook.
      true   every install and upgrade
      false  never
Each check inside the Job is further skipped for a service on IAM auth, which
has no static password to log in with.
*/}}
{{- define "neuraltrust-platform.postgresql.schemaPreflight.enabled" -}}
{{- $pg := default dict (default dict .Values.global).postgresql -}}
{{- $sp := default dict $pg.schemaPreflight -}}
{{- $raw := $sp.enabled -}}
{{- if eq (toString (default "" $raw) | trim | lower) "auto" -}}{{- $raw = "" -}}{{- end -}}
{{- $mode := include "neuraltrust-platform.tristate" (dict "raw" $raw "path" "global.postgresql.schemaPreflight.enabled" "hint" "the schema preflight") -}}
{{- $on := or (eq $mode "on") (and (eq $mode "auto") .Release.IsInstall) -}}
{{- $host := "" -}}
{{- if $pg.host -}}{{- $host = $pg.host | toString -}}{{- end -}}
{{- $inCluster := and (include "neuraltrust-platform.postgresql.deploy" .) (eq $host "") -}}
{{- $external := and (eq (include "neuraltrust-platform.isExternal" .) "true") (ne (include "neuraltrust-platform.isSaas" .) "true") -}}
{{- if and $on $external (eq (include "neuraltrust-platform.postgresRequired" .) "true") (not $inCluster) (ne (include "neuraltrust-platform.postgresql.managedBootstrap.enabled" .) "true") -}}true{{- end -}}
{{- end -}}

{{/*
The console's PostgreSQL connection settings, as the chart writes them into
`postgresql-secrets`: host, port, user, database and sslMode, as YAML for
`fromYaml`. One source for platform-secrets.yaml, postgresql/secrets.yaml and
the schema preflight, so what the preflight checks is what the console uses.

Precedence: global.postgresql.* when set; else the control-plane-api overlay
(control-plane-api.controlPlane.components.postgresql.secrets.*); else the
in-cluster defaults. The overlay's chart-default host, control-plane-postgresql,
never shadows an explicit global.postgresql.host.
*/}}
{{- define "neuraltrust-platform.postgresql.consoleConn" -}}
{{- $globalPg := default dict (default dict .Values.global).postgresql -}}
{{- $cpApiRoot := default dict (index .Values "control-plane-api") -}}
{{- $s := default dict (default dict (default dict (default dict $cpApiRoot.controlPlane).components).postgresql).secrets -}}
{{- $deploy := true -}}
{{- if hasKey $globalPg "deploy" -}}{{- $deploy = $globalPg.deploy -}}{{- end -}}
{{- $host := "control-plane-postgresql" -}}
{{- if and $globalPg.host (ne ($globalPg.host | toString) "") -}}{{- $host = $globalPg.host | toString -}}
{{- else if and $s.host (ne ($s.host | toString) "") (ne ($s.host | toString) "control-plane-postgresql") -}}{{- $host = $s.host | toString -}}
{{- end -}}
{{- $port := "5432" -}}
{{- if $globalPg.port -}}{{- $port = $globalPg.port | toString -}}
{{- else if and $s.port (ne ($s.port | toString) "") -}}{{- $port = $s.port | toString -}}
{{- end -}}
{{- $user := "neuraltrust" -}}
{{- if and $globalPg.user (ne ($globalPg.user | toString) "") -}}{{- $user = $globalPg.user | toString -}}
{{- else if and $s.user (ne ($s.user | toString) "") -}}{{- $user = $s.user | toString -}}
{{- end -}}
{{- $db := "neuraltrust" -}}
{{- if and $globalPg.database (ne ($globalPg.database | toString) "") -}}{{- $db = $globalPg.database | toString -}}
{{- else if and $s.database (ne ($s.database | toString) "") -}}{{- $db = $s.database | toString -}}
{{- end -}}
{{- $iam := eq (include "neuraltrust-platform.postgresql.iam" .) "true" -}}
{{- $sslMode := $globalPg.sslMode | default (ternary "disable" (ternary "require" "prefer" $iam) $deploy) -}}
host: {{ $host | quote }}
port: {{ $port | quote }}
user: {{ $user | quote }}
database: {{ $db | quote }}
sslMode: {{ $sslMode | toString | quote }}
{{- end -}}

{{/*
PostgreSQL connection scalars. In hybrid every service connects to the shared
`control-plane-postgresql` Service; in external, callers overlay their own
host/port under their subchart values. These helpers always return sensible
defaults matching the in-cluster Service.
*/}}
{{- define "neuraltrust-platform.postgresql.host" -}}
control-plane-postgresql
{{- end }}

{{- define "neuraltrust-platform.postgresql.port" -}}
5432
{{- end }}

{{- define "neuraltrust-platform.postgresql.user" -}}
{{- include "neuraltrust-platform.v2.hybridPg.user" . -}}
{{- end }}

{{- define "neuraltrust-platform.postgresql.database" -}}
{{- include "neuraltrust-platform.v2.hybridPg.database" . -}}
{{- end }}

{{/*
imagePullSecrets for the umbrella-owned in-cluster PostgreSQL Deployment.
Priority: global.postgresql.image.imagePullSecrets → global.imagePullSecrets →
chart default `gcr-secret`. Set either list to ["none"] to suppress (IAM /
Workload Identity clusters that pull without a pull secret).
*/}}
{{- define "neuraltrust-platform.postgresql.imagePullSecrets" -}}
{{- $pg := default dict (default dict .Values.global).postgresql -}}
{{- $img := default dict $pg.image -}}
{{- $global := default dict .Values.global -}}
{{- $secrets := list -}}
{{- $suppress := false -}}
{{- range (default (list) $img.imagePullSecrets) -}}
  {{- $name := "" -}}
  {{- if kindIs "map" . -}}{{- $name = .name | default "" -}}
  {{- else if kindIs "string" . -}}{{- $name = . -}}
  {{- end -}}
  {{- if eq $name "none" -}}{{- $suppress = true -}}
  {{- else if and $name (ne $name "") -}}
    {{- $secrets = append $secrets $name -}}
  {{- end -}}
{{- end -}}
{{- if and (eq (len $secrets) 0) (not $suppress) -}}
  {{- range (default (list) $global.imagePullSecrets) -}}
    {{- $name := "" -}}
    {{- if kindIs "map" . -}}{{- $name = .name | default "" -}}
    {{- else if kindIs "string" . -}}{{- $name = . -}}
    {{- end -}}
    {{- if eq $name "none" -}}{{- $suppress = true -}}
    {{- else if and $name (ne $name "") -}}
      {{- $secrets = append $secrets $name -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- if and (eq (len $secrets) 0) (not $suppress) -}}
  {{- $secrets = append $secrets "gcr-secret" -}}
{{- end -}}
{{- if gt (len $secrets) 0 -}}
imagePullSecrets:
{{ range $secrets }}  - name: {{ . }}
{{ end -}}
{{- end -}}
{{- end -}}

{{/*
imagePullSecrets for control-plane-app / control-plane-api (and the MCP
signing-key Job that must pull the same image).

Precedence (most specific first):
  1. <subchart>.controlPlane.imagePullSecrets  (string; hasKey so ""/"none" suppress)
  2. <subchart>.imagePullSecrets               (string; unset/empty falls through)
  3. global.imagePullSecrets                   (list of names or {name}; ["none"] suppresses)
  4. chart default `gcr-secret`

Call with a dict so the umbrella Job can resolve against control-plane-app
values while subchart Deployments pass their own .Values root:

  {{- include "neuraltrust-platform.controlPlane.imagePullSecrets" (dict "root" .Values "global" .Values.global) | nindent 6 }}
*/}}
{{- define "neuraltrust-platform.controlPlane.imagePullSecrets" -}}
{{- $root := default dict .root -}}
{{- $global := default dict .global -}}
{{- $cp := default dict $root.controlPlane -}}
{{- $secrets := list -}}
{{- $suppress := false -}}
{{- $chosen := false -}}
{{- if hasKey $cp "imagePullSecrets" -}}
  {{- $chosen = true -}}
  {{- $v := $cp.imagePullSecrets -}}
  {{- if or (not $v) (eq ($v | toString) "") (eq ($v | toString) "none") -}}
    {{- $suppress = true -}}
  {{- else if kindIs "string" $v -}}
    {{- $secrets = append $secrets $v -}}
  {{- end -}}
{{- end -}}
{{- if not $chosen -}}
  {{- $v := $root.imagePullSecrets | default "" -}}
  {{- if $v -}}
    {{- $chosen = true -}}
    {{- if eq ($v | toString) "none" -}}
      {{- $suppress = true -}}
    {{- else if kindIs "string" $v -}}
      {{- $secrets = append $secrets $v -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- if and (not $chosen) (not $suppress) -}}
  {{- range (default (list) $global.imagePullSecrets) -}}
    {{- $name := "" -}}
    {{- if kindIs "map" . -}}{{- $name = .name | default "" -}}
    {{- else if kindIs "string" . -}}{{- $name = . -}}
    {{- end -}}
    {{- if eq $name "none" -}}
      {{- $suppress = true -}}
      {{- $secrets = list -}}
    {{- else if and $name (ne $name "") -}}
      {{- $secrets = append $secrets $name -}}
    {{- end -}}
  {{- end -}}
  {{- if or $suppress (gt (len $secrets) 0) -}}
    {{- $chosen = true -}}
  {{- end -}}
{{- end -}}
{{- if and (not $suppress) (eq (len $secrets) 0) -}}
  {{- $secrets = append $secrets "gcr-secret" -}}
{{- end -}}
{{- if gt (len $secrets) 0 -}}
imagePullSecrets:
{{- range $secrets }}
  - name: {{ . }}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Shared imagePullSecrets resolver for the product subcharts (AUT-427).

Nine subcharts carried byte-identical copies of this logic and all nine shared the
same defect: the list branch appended every element unfiltered, so
`global.imagePullSecrets: ["none"]` rendered a phantom `- name: none` referencing a
Secret that does not exist — while each helper's own doc comment claimed it emitted
nothing for "none". Fixing that once is why they now delegate here instead of each
keeping a copy. charts/clickhouse, charts/firewall and charts/watchdog inlined their
own variants and delegate here too.

Precedence: local key → global.imagePullSecrets → `gcr-secret`, the same order
as the controlPlane helper above. The product charts used to pin "gcr-secret" in
their own values.yaml, so the global list never won unless the operator cleared
each pin; the default now lives here instead and the pins are gone.

Unset and empty are deliberately different, so no existing values file changes
meaning:
  * unset (nil)     → global, else `gcr-secret`
  * "" or []        → global, else nothing (the established IAM opt-out)
  * "none"          → nothing, at either level

Accepts a string or a list of strings / {name:} maps on either side. A "none" at
either level suppresses entirely and clears anything already collected, matching
the controlPlane helper's semantics so there is one rule to learn.

  {{- include "neuraltrust-platform.subchart.imagePullSecrets" (dict "local" .Values.imagePullSecrets "global" .Values.global) | nindent 6 }}
*/}}
{{- define "neuraltrust-platform.subchart.imagePullSecrets" -}}
{{- $global := default dict .global -}}
{{- $src := .local -}}
{{- $fallback := kindIs "invalid" .local -}}
{{- if not $src -}}
  {{- $src = $global.imagePullSecrets -}}
{{- end -}}
{{- $secrets := list -}}
{{- $suppress := false -}}
{{- if kindIs "string" $src -}}
  {{- if eq $src "none" -}}{{- $suppress = true -}}
  {{- else if ne $src "" -}}{{- $secrets = append $secrets $src -}}
  {{- end -}}
{{- else if kindIs "slice" $src -}}
  {{- range $src -}}
    {{- $name := "" -}}
    {{- if kindIs "string" . -}}{{- $name = . -}}
    {{- else if kindIs "map" . -}}{{- $name = .name | default "" -}}
    {{- end -}}
    {{- if eq $name "none" -}}
      {{- $suppress = true -}}
      {{- $secrets = list -}}
    {{- else if and $name (ne $name "") (not $suppress) -}}
      {{- $secrets = append $secrets $name -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- if and $fallback (not $suppress) (eq (len $secrets) 0) -}}
  {{- $secrets = append $secrets "gcr-secret" -}}
{{- end -}}
{{- if and (not $suppress) (gt (len $secrets) 0) -}}
imagePullSecrets:
{{- range $secrets }}
  - name: {{ . }}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Replica count for a workload. Every chart names the key `replicas`; four used
`replicaCount` (control-plane-api, control-plane-app, clickhouse, watchdog) and
still accept it as a deprecated alias. The alias wins when set: no chart default
carries it any more, so a value there can only be an operator's override.

  {{ include "neuraltrust-platform.replicas" (dict "values" $api "default" 2) }}
*/}}
{{- define "neuraltrust-platform.replicas" -}}
{{- $v := default dict .values -}}
{{- if not (kindIs "invalid" $v.replicaCount) -}}
{{- default .default $v.replicaCount | int -}}
{{- else -}}
{{- default .default $v.replicas | int -}}
{{- end -}}
{{- end -}}

{{/*
Component-level PostgreSQL config accessor kept for umbrella templates that
still read via a helper. Empty in v2 because the shared Postgres config lives
under `global.postgresql`.
*/}}
{{- define "neuraltrust-platform.postgresql.componentConfig" -}}
{{- dict | toYaml -}}
{{- end -}}

{{/*
Resolve a secret value with auto-generation support.
Priority: explicit value > existing value in cluster > generate random.
*/}}
{{- define "neuraltrust-platform.resolveSecret" -}}
{{- $value := .value }}
{{- $existingSecret := .existingSecret }}
{{- $secretKey := .secretKey }}
{{- $length := 64 }}
{{- if .length }}
  {{- $length = .length | int }}
{{- end }}
{{- if and $value (ne ($value | toString) "") }}
  {{- $value }}
{{- else if and $existingSecret (kindIs "map" $existingSecret) }}
  {{- if and (index $existingSecret "data") (hasKey (index $existingSecret "data") $secretKey) }}
    {{- index $existingSecret.data $secretKey | b64dec }}
  {{- else }}
    {{- randAlphaNum $length }}
  {{- end }}
{{- else }}
  {{- randAlphaNum $length }}
{{- end }}
{{- end }}

{{/*
Check if autoGenerateSecrets is enabled.
*/}}
{{- define "neuraltrust-platform.autoGenerateSecrets" -}}
{{- $autoGenerate := true }}
{{- if and .Values.global (hasKey .Values.global "autoGenerateSecrets") }}
  {{- $autoGenerate = .Values.global.autoGenerateSecrets }}
{{- end }}
{{- if $autoGenerate }}true{{- end }}
{{- end }}

{{/*
One optional key of control-plane-secrets, base64-encoded for `data`: the value
configured in values, else the value already in the live Secret (an operator may
have patched it in by hand, and dropping the key from the manifest would delete
it on upgrade), else empty, which leaves the key out.
  (dict "value" $v "existing" $liveSecret "key" "OPENAI_API_KEY")
*/}}
{{- define "neuraltrust-platform.controlPlaneSecret.liveOrValue" -}}
{{- if .value -}}{{- .value | toString | b64enc -}}
{{- else if and .existing .existing.data (index .existing.data .key) -}}{{- index .existing.data .key -}}
{{- end -}}
{{- end }}

{{/*
Whether the chart owns the per-service Secrets (`<service>-secrets`). It then
renders one only when something is left to store in it, so a workload's envFrom
of it is optional. When the operator supplies them (autoGenerateSecrets=false
or preserveExistingSecrets) the reference stays required, so a missing Secret
still fails loudly.
*/}}
{{- define "neuraltrust-platform.serviceSecret.chartOwned" -}}
{{- if and (eq (include "neuraltrust-platform.autoGenerateSecrets" .) "true") (not (default dict .Values.global).preserveExistingSecrets) -}}true{{- end -}}
{{- end }}

{{/*
Effective v2 service database name, keyed on deployment mode.
  - hybrid:   all services share one DB (global.postgresql.database).
  - external: each service owns its own DB (falls back to per-service default).
Explicit value always wins.
Usage: {{ include "neuraltrust-platform.v2.dbName" (dict "ctx" . "explicit" .Values.database.name "external" "agentgateway") }}
*/}}
{{- define "neuraltrust-platform.v2.dbName" -}}
{{- if .explicit -}}
{{- .explicit -}}
{{- else if eq (include "neuraltrust-platform.isExternal" .ctx) "true" -}}
{{- .external -}}
{{- else -}}
{{- include "neuraltrust-platform.v2.hybridPg.database" .ctx -}}
{{- end -}}
{{- end }}

{{/*
Resolve one datastore connection scalar for a v2 service, in precedence order:
  1. the per-service override (`<service>.database.*` / `<service>.redis.*`)
  2. the matching `global.postgresql.*` / `global.redis.*` entry
  3. the chart default

Step 2 is what lets a managed Aurora/ElastiCache endpoint be declared once on
the global block instead of repeated in every per-service block.

Inheritance is deliberately NOT gated on `global.<block>.deploy`. The shared
`postgresql-secrets` / `redis-secrets` that the control plane and data-plane-api
consume already honour an explicit global host whatever `deploy` says (see
`neuraltrust-platform.v2.hybridPg.host` and
`neuraltrust-platform.dataPlaneApi.redisUrl`), so gating it here would let half
the platform dial the managed endpoint while the runtimes dialled the in-cluster
Service. `deploy` decides whether the chart also runs a datastore of its own;
it does not decide who is allowed to read the endpoint.

An empty per-service value inherits, and Helm renders a boolean `false` as an
empty string here, so `--set <service>.redis.tls=false` does NOT opt out of an
inherited `global.redis.tls: true` — it inherits. Use the quoted string instead,
`--set-string <service>.redis.tls=false` or `tls: "false"` in a values file,
which is non-empty and therefore wins. Same for `username`, where `""` cannot
mean "AUTH as the default user" while a global ACL username is set. This matches
how `dataPlaneApi.redisUrl` has always resolved `tls`/`username`.

Only these keys inherit: `host`, `port` and `sslMode` under `<service>.database`,
and `host`, `port`, `username`, `tls` and `password` under `<service>.redis`.
Neighbours such as `tlsInsecureVerify`, `db`, `iamAuth`, `awsRegion`, `cacheName`
and `awsServerless` have no `global.*` counterpart and stay per-service; setting
them on a global block does nothing.

`ctx` is optional; without it only the per-service value and the default apply.

Usage: {{ include "neuraltrust-platform.datastore.scalar" (dict "ctx" . "block" "postgresql" "key" "host" "value" .Values.database.host "default" "control-plane-postgresql") }}
*/}}
{{- define "neuraltrust-platform.datastore.scalar" -}}
{{- $global := default dict (default dict (default dict .ctx).Values).global -}}
{{- $block := default dict (index $global .block) -}}
{{- $inherited := "" -}}
{{- if hasKey $block .key -}}
{{- $inherited = index $block .key -}}
{{- end -}}
{{- .value | default $inherited | default (.default | default "") -}}
{{- end }}

{{/*
PostgreSQL connection scalars for a v2 service.
Usage: {{ include "neuraltrust-platform.postgres.host" (dict "ctx" . "host" .Values.database.host) }}
*/}}
{{- define "neuraltrust-platform.postgres.host" -}}
{{- include "neuraltrust-platform.datastore.scalar" (dict "ctx" .ctx "block" "postgresql" "key" "host" "value" .host "default" "control-plane-postgresql") -}}
{{- end }}

{{- define "neuraltrust-platform.postgres.port" -}}
{{- include "neuraltrust-platform.datastore.scalar" (dict "ctx" .ctx "block" "postgresql" "key" "port" "value" .port "default" 5432) -}}
{{- end }}

{{- define "neuraltrust-platform.postgres.sslMode" -}}
{{- include "neuraltrust-platform.datastore.scalar" (dict "ctx" .ctx "block" "postgresql" "key" "sslMode" "value" .sslMode "default" "prefer") -}}
{{- end }}

{{/*
Redis connection scalars for a v2 service. `username` and `tls` have no default:
callers emit the env var only when the resolved value is non-empty.
*/}}
{{- define "neuraltrust-platform.redis.host" -}}
{{- include "neuraltrust-platform.datastore.scalar" (dict "ctx" .ctx "block" "redis" "key" "host" "value" .host "default" "redis") -}}
{{- end }}

{{- define "neuraltrust-platform.redis.port" -}}
{{- include "neuraltrust-platform.datastore.scalar" (dict "ctx" .ctx "block" "redis" "key" "port" "value" .port "default" 6379) -}}
{{- end }}

{{- define "neuraltrust-platform.redis.username" -}}
{{- include "neuraltrust-platform.datastore.scalar" (dict "ctx" .ctx "block" "redis" "key" "username" "value" .username) -}}
{{- end }}

{{- define "neuraltrust-platform.redis.tls" -}}
{{- include "neuraltrust-platform.datastore.scalar" (dict "ctx" .ctx "block" "redis" "key" "tls" "value" .tls) -}}
{{- end }}

{{/*
Cloud-managed Redis settings for the Redis clients (TrustGate, TrustGuard,
data-plane-api). All opt-in, and only for a Redis the chart does not run
(global.redis.deploy=false):

  redis.gcpIam   global.redis.authMode=iam with global.gcpIdentity: the services
                 send a Google access token as the AUTH password (REDIS_LOGIN=gcp),
                 as Memorystore for Redis Cluster / Valkey with IAM auth expects.
  redis.cluster  global.redis.cluster: a cluster client seeded from host:port
                 (REDIS_CLUSTER=true). Database 0 only.
  redis.caFile   global.redis.caSecret.name: the server CA bundle, mounted by
                 redis.caVolume / redis.caVolumeMount (REDIS_TLS_CA_FILE).
*/}}
{{- define "neuraltrust-platform.redis.external" -}}
{{- $r := default dict (default dict .Values.global).redis -}}
{{- $deploy := true -}}
{{- if hasKey $r "deploy" -}}{{- $deploy = $r.deploy -}}{{- end -}}
{{- if not $deploy -}}true{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.redis.gcpIam" -}}
{{- $r := default dict (default dict .Values.global).redis -}}
{{- if and (eq (include "neuraltrust-platform.redis.external" .) "true") (eq ($r.authMode | default "password" | toString | lower) "iam") (eq (include "neuraltrust-platform.postgres.tokenProvider" .) "gcp") -}}true{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.redis.cluster" -}}
{{- $r := default dict (default dict .Values.global).redis -}}
{{- if and (eq (include "neuraltrust-platform.redis.external" .) "true") $r.cluster -}}true{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.redis.caSecret" -}}
{{- $r := default dict (default dict .Values.global).redis -}}
{{- if eq (include "neuraltrust-platform.redis.external" .) "true" -}}
{{- (default dict $r.caSecret).name | default "" -}}
{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.redis.caFile" -}}
{{- if include "neuraltrust-platform.redis.caSecret" . -}}/etc/neuraltrust/redis-ca/ca.pem{{- end -}}
{{- end }}

{{/*
Env for a Redis client container. `skip` takes the component's extraEnv so an
operator override wins without a duplicate name. `jobs` (data-plane-api) also
names the CA Secret for the evaluation Jobs it creates, which mount it themselves.
Usage: {{ include "neuraltrust-platform.redis.cloudEnv" (dict "ctx" . "skip" .Values.extraEnv) }}
*/}}
{{- define "neuraltrust-platform.redis.cloudEnv" -}}
{{- $ctx := .ctx -}}
{{- $skip := list -}}
{{- range $e := (default list .skip) -}}{{- $skip = append $skip $e.name -}}{{- end -}}
{{- if and (eq (include "neuraltrust-platform.redis.gcpIam" $ctx) "true") (not (has "REDIS_LOGIN" $skip)) }}
- name: REDIS_LOGIN
  value: "gcp"
{{- end }}
{{- if and (eq (include "neuraltrust-platform.redis.cluster" $ctx) "true") (not (has "REDIS_CLUSTER" $skip)) }}
- name: REDIS_CLUSTER
  value: "true"
{{- end }}
{{- with include "neuraltrust-platform.redis.caFile" $ctx }}
{{- if not (has "REDIS_TLS_CA_FILE" $skip) }}
- name: REDIS_TLS_CA_FILE
  value: {{ . | quote }}
{{- end }}
{{- if $.jobs }}
{{- $r := default dict (default dict $ctx.Values.global).redis }}
- name: K8S_JOB_REDIS_CA_SECRET_NAME
  value: {{ include "neuraltrust-platform.redis.caSecret" $ctx | quote }}
- name: K8S_JOB_REDIS_CA_SECRET_KEY
  value: {{ (default dict $r.caSecret).key | default "ca.pem" | quote }}
{{- end }}
{{- end }}
{{- end -}}

{{- define "neuraltrust-platform.redis.caVolume" -}}
{{- with include "neuraltrust-platform.redis.caSecret" . }}
{{- $r := default dict (default dict $.Values.global).redis }}
- name: redis-ca
  secret:
    secretName: {{ . | quote }}
    items:
    - key: {{ (default dict $r.caSecret).key | default "ca.pem" | quote }}
      path: ca.pem
{{- end }}
{{- end }}

{{- define "neuraltrust-platform.redis.caVolumeMount" -}}
{{- if include "neuraltrust-platform.redis.caSecret" . }}
- name: redis-ca
  mountPath: /etc/neuraltrust/redis-ca
  readOnly: true
{{- end }}
{{- end }}

{{/*
Operator-supplied datastore credentials (AUT-411).

A service's password normally lands in the Secret the chart renders for it, which
means it has to be written into the values file first. Naming a pre-created
Secret under `<datastore>.existingSecret` instead keeps the credential out of
values and out of Helm release history: the key is omitted from the rendered
Secret (see `datastore.credentialIsExternal`) and the container reads it straight
from the operator's Secret through the env entry below.

An explicit `env` entry outranks the same name arriving via `envFrom`, but we do
not rely on that — the key is absent from the chart Secret whenever this fires,
so there is only ever one source.

  ctx      the subchart context
  ref      the `existingSecret` map (name, key; `optional` true for a
           reference the chart inferred rather than one the operator named)
  envName  the variable the runtime reads
  default  key to read when `ref.key` is unset, normally envName
*/}}
{{- define "neuraltrust-platform.datastore.credentialEnv" -}}
{{- $ref := default dict .ref -}}
{{- if $ref.name -}}
- name: {{ .envName }}
  valueFrom:
    secretKeyRef:
      name: {{ $ref.name | quote }}
      key: {{ $ref.key | default (.default | default .envName) | quote }}
      {{- if $ref.optional }}
      optional: true
      {{- end }}
{{- end -}}
{{- end }}

{{/*
Where a service's Redis password comes from, as `name`/`key` YAML (empty when
the chart writes it, or there is none):

  1. the service's own `redis.existingSecret`, as named;
  2. else, unless the service pins an inline `redis.password`, the
     `global.redis.existingSecret` every consumer shares (key
     `keys.password`). It is optional: a Secret that names the Redis but holds
     no password (one without auth) must not stop the pod.

GCP IAM logins (global.redis.authMode=iam) send a token and read no password.

  (dict "ctx" . "redis" .Values.redis)
*/}}
{{- define "neuraltrust-platform.redis.passwordRef" -}}
{{- $redis := default dict .redis -}}
{{- $own := default dict $redis.existingSecret -}}
{{- $ges := default dict (default dict (default dict .ctx.Values.global).redis).existingSecret -}}
{{- if $own.name -}}
{{- toYaml $own -}}
{{- else if and $ges.name (not ($redis.password | default "")) (ne (include "neuraltrust-platform.redis.gcpIam" .ctx) "true") -}}
name: {{ $ges.name | quote }}
key: {{ (default dict $ges.keys).password | default "REDIS_PASSWORD" | quote }}
optional: true
{{- end -}}
{{- end }}

{{/*
True when a pre-created Secret owns the credential, so the chart must not write
that key itself. Kept separate from the env helper so Secret templates can ask
the question without emitting anything.
*/}}
{{- define "neuraltrust-platform.datastore.credentialIsExternal" -}}
{{- $ref := default dict .ref -}}
{{- if $ref.name -}}true{{- end -}}
{{- end }}

{{/*
The same hook for the control-plane PostgreSQL role (AUT-413).

It needed its own pair of helpers because that password is not just a key in a
Secret: the chart used to bake it into `POSTGRES_PRISMA_URL` and
`SENSIBLE_PG_DSN` while rendering, which is why it was the last credential that
had to sit in a values file. Nothing composes a DSN from this password any more
— the app, the telemetry exporters (RUN-1086) and DataAgent (RUN-1093) all build
connections from the discrete POSTGRES_* / DB_* parts — so the password can
arrive as a reference in both external and hybrid.

Requires TrustGate / TrustGuard / DataAgent images that fall back to discrete
parts when no DSN is configured. Older images still expect SENSIBLE_PG_DSN.

Callable from the umbrella or from a subchart, since `global` is merged into
both. Takes the whole `.Values.global.postgresql.passwordSecret` map.
*/}}
{{- define "neuraltrust-platform.postgresql.passwordSecretRef" -}}
{{- if eq (include "neuraltrust-platform.postgresql.generatedAdmin" .) "true" -}}
name: {{ include "neuraltrust-platform.secretsGenerator.name" . | quote }}
key: POSTGRES_PASSWORD
{{- else -}}
{{- default dict (default dict (default dict .Values.global).postgresql).passwordSecret | toYaml -}}
{{- end -}}
{{- end }}

{{/*
Whether the control-plane password comes from an operator Secret.

IAM auth answers false however the hook is set: there is no static password to
redirect, and every doc says the credential hooks are ignored under IAM. Keeping
that here rather than in each call site means one answer for the env entries, the
omitted Secret keys and the validation.
*/}}
{{- define "neuraltrust-platform.postgresql.passwordIsExternal" -}}
{{- $ref := (include "neuraltrust-platform.postgresql.passwordSecretRef" . | fromYaml) -}}
{{- if and $ref.name (ne (include "neuraltrust-platform.postgresql.iam" .) "true") -}}true{{- end -}}
{{- end }}

{{/*
Whether the shared `postgresql-secrets` describes an IAM (token) login.

`global.postgresql.authMode`, falling back to the external control-plane overlay
`control-plane-api.controlPlane.components.postgresql.authMode`, and only against
a managed Postgres: the chart's own Postgres (`deploy`, default true) has no
token path, so `authMode: iam` is ignored there, as values.yaml documents.

Both emitters of `postgresql-secrets` (templates/platform-secrets.yaml, and
templates/postgresql/secrets.yaml when autoGenerateSecrets is false) read this,
so the same values cannot produce a different POSTGRES_LOGIN, auth mode or
password depending on which one runs.
*/}}
{{- define "neuraltrust-platform.postgresql.iam" -}}
{{- $globalPg := default dict (default dict .Values.global).postgresql -}}
{{- $cpApiPg := default dict (default dict (default dict (default dict (index .Values "control-plane-api")).controlPlane).components).postgresql -}}
{{- $deploy := true -}}
{{- if hasKey $globalPg "deploy" -}}{{- $deploy = $globalPg.deploy -}}{{- end -}}
{{- $authMode := "password" -}}
{{- if and $globalPg.authMode (ne ($globalPg.authMode | toString) "") -}}{{- $authMode = $globalPg.authMode | toString | lower -}}
{{- else if and $cpApiPg.authMode (ne ($cpApiPg.authMode | toString) "") -}}{{- $authMode = $cpApiPg.authMode | toString | lower -}}
{{- end -}}
{{- if and (eq $authMode "iam") (not $deploy) -}}true{{- end -}}
{{- end }}

{{/*
The POSTGRES_PASSWORD env entry, pointing at the operator's Secret when the hook
is set and at the chart's own otherwise.

Strictness follows ownership rather than the call site. A reference into the
chart's own Secret stays optional, so a pre-provisioned Secret without the key
leaves the service to fail its own config validation instead of leaving the pod
unable to start. A reference the operator wrote by hand is hard: a typo in
`passwordSecret.key` should stop the pod with CreateContainerConfigError, not
quietly build a password-less connection and surface as an authentication
failure with nothing pointing at the cause.

  ctx       the subchart context
  secret    Secret holding the chart's own copy, when the hook is unset
  optional  pass false to force a hard reference to the chart's own Secret too
*/}}
{{- define "neuraltrust-platform.postgresql.passwordEnv" -}}
{{- $isExternal := eq (include "neuraltrust-platform.postgresql.passwordIsExternal" .ctx) "true" -}}
{{- $ref := (include "neuraltrust-platform.postgresql.passwordSecretRef" .ctx | fromYaml) -}}
{{- $name := .secret -}}
{{- $key := "POSTGRES_PASSWORD" -}}
{{- if $isExternal -}}
{{- $name = $ref.name -}}
{{- $key = $ref.key | default "POSTGRES_PASSWORD" -}}
{{- end -}}
{{- /* envName lets hybrid gateways inject the same credential as DB_PASSWORD
       (what TrustGate/TrustGuard read) while control-plane consumers keep
       POSTGRES_PASSWORD. The Secret key is always the Postgres family name
       unless passwordSecret redirects it. */}}
- name: {{ .envName | default "POSTGRES_PASSWORD" }}
  valueFrom:
    secretKeyRef:
      name: {{ $name | quote }}
      key: {{ $key | quote }}
      {{- if and (not $isExternal) (ne (.optional | toString) "false") }}
      optional: true
      {{- end }}
{{- end }}

{{/*
The one Redis credential, resolved the same way as the endpoint. External mode
has three consumers of it — the two gateway Secrets and the DSN composed into
`data-plane-jwt-secret` — and they used to need the password written out once
each. Postgres deliberately has no equivalent: external gives every service its
own role, so a single inherited password would be wrong more often than right.

Note the chart's own Redis has no `--requirepass`, so `global.redis.password`
belongs to a managed cache only. `validate-values.yaml` rejects the unambiguous
mistake (a password set while we deploy Redis ourselves and no host is named)
rather than letting all three consumers fail to authenticate at runtime.
*/}}
{{- define "neuraltrust-platform.redis.password" -}}
{{- include "neuraltrust-platform.datastore.scalar" (dict "ctx" .ctx "block" "redis" "key" "password" "value" .password) -}}
{{- end }}

{{/*
Whether the firewall backs its score/decision caches with Redis
(FIREWALL_CACHE_REDIS). Optional: the firewall works without it.

A firewall pod with REDIS_HOST set pings Redis at startup and exits when it
cannot connect, so this is "true" only when a Redis exists: the in-cluster one
(global.redis.deploy) or an explicit global.redis.host. Cluster mode is left
out because the firewall client is standalone and fails multi-key reads there.

`fw` is the firewall values block: .Values.firewall in the subchart,
.Values.firewall.firewall in the umbrella.
Usage: {{ include "neuraltrust-platform.firewall.redis.enabled" (dict "ctx" . "fw" .Values.firewall) }}
*/}}
{{- define "neuraltrust-platform.firewall.redis.enabled" -}}
{{- $r := default dict (default dict .ctx.Values.global).redis -}}
{{- $fwRedis := default dict (default dict .fw).redis -}}
{{- $on := true -}}
{{- if hasKey $fwRedis "enabled" -}}{{- $on = $fwRedis.enabled -}}{{- end -}}
{{- $exists := or (ne (include "neuraltrust-platform.redis.external" .ctx) "true") $r.host -}}
{{- if and $on $exists (ne (include "neuraltrust-platform.redis.cluster" .ctx) "true") -}}true{{- end -}}
{{- end }}

{{/*
The firewall's REDIS_LOGIN: "aws" or "azure" from firewall.redis.login, "gcp"
from global.redis.authMode=iam (Memorystore), else "" for a password login or
when the cache is off.
Usage: {{ include "neuraltrust-platform.firewall.redis.login" (dict "ctx" . "fw" .Values.firewall) }}
*/}}
{{- define "neuraltrust-platform.firewall.redis.login" -}}
{{- if eq (include "neuraltrust-platform.firewall.redis.enabled" .) "true" -}}
{{- $fwRedis := default dict (default dict .fw).redis -}}
{{- with $fwRedis.login | default "" | toString | trim | lower -}}
{{- . -}}
{{- else -}}
{{- if eq (include "neuraltrust-platform.redis.gcpIam" .ctx) "true" -}}gcp{{- end -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
The firewall's inline REDIS_PASSWORD. Lives in firewall-secrets, never the
ConfigMap. Empty for the IAM logins, which ignore it, and when
global.redis.existingSecret holds the password instead.
Usage: {{ include "neuraltrust-platform.firewall.redis.password" (dict "ctx" . "fw" .Values.firewall) }}
*/}}
{{- define "neuraltrust-platform.firewall.redis.password" -}}
{{- if and (eq (include "neuraltrust-platform.firewall.redis.enabled" .) "true") (not (include "neuraltrust-platform.firewall.redis.login" .)) (not (include "neuraltrust-platform.firewall.redis.existingSecret" .)) -}}{{- include "neuraltrust-platform.redis.password" (dict "ctx" .ctx "password" "") -}}
{{- end -}}
{{- end }}

{{/*
The operator Secret holding the firewall's Redis password, as
`name: …` / `key: …` YAML: global.redis.existingSecret, the Secret every other
Redis consumer reads it from. Empty for the IAM logins and when the cache is off.
*/}}
{{- define "neuraltrust-platform.firewall.redis.existingSecret" -}}
{{- if and (eq (include "neuraltrust-platform.firewall.redis.enabled" .) "true") (not (include "neuraltrust-platform.firewall.redis.login" .)) -}}
{{- $es := default dict (default dict (default dict .ctx.Values.global).redis).existingSecret -}}
{{- with $es.name }}
name: {{ . | quote }}
key: {{ (default dict $es.keys).password | default "REDIS_PASSWORD" | quote }}
optional: true
{{- end -}}
{{- end -}}
{{- end }}

{{/*
The firewall's REDIS_PASSWORD env entry: from global.redis.existingSecret when
the operator supplies one, else from firewall-secrets when an inline password
is set. Nothing for the IAM logins or a Redis without a password.
Usage: {{ include "neuraltrust-platform.firewall.redis.passwordEnv" (dict "ctx" . "fw" .Values.firewall) }}
*/}}
{{- define "neuraltrust-platform.firewall.redis.passwordEnv" -}}
{{- with include "neuraltrust-platform.firewall.redis.existingSecret" . | fromYaml -}}
{{- include "neuraltrust-platform.datastore.credentialEnv" (dict "ref" . "envName" "REDIS_PASSWORD") -}}
{{- else -}}
{{- if include "neuraltrust-platform.firewall.redis.password" . -}}
- name: REDIS_PASSWORD
  valueFrom:
    secretKeyRef:
      name: firewall-secrets
      key: REDIS_PASSWORD
{{- end -}}
{{- end -}}
{{- end }}

{{/*
Firewall placement. The firewall serves TrustGuard (and TrustGate complexity
scoring), reached one of three ways:

  in-cluster  this release deploys the firewall subchart.
  hosted      the NeuralTrust-hosted firewall. Each product authenticates with
              its own FIREWALL_JWT (trustguard.firewall.jwt,
              agentgateway.firewall.jwt), which carries the URL, so no signing
              key reaches the install.
  external    a firewall the operator runs, at global.firewall.baseURL, signed
              with the JWT_SECRET it holds.

global.firewall.deploy unset means the hosted firewall in every mode;
deploy=true runs it in-cluster. Hosted and external are both "not deployed";
which one a product uses depends on whether it has a FIREWALL_JWT, and
validate-values.yaml rejects a TrustGuard with neither.

Under `global` because the firewall, TrustGuard and agentgateway are sibling
subcharts: none of them can read a value under another's root.

  firewall.deploy      "true" when this release runs the firewall.
  firewall.external    "true" when TrustGuard is on and the firewall runs elsewhere.
  firewall.signingKey  "true" when a firewall JWT_SECRET exists to sign with:
                       the in-cluster one, or an external firewall's key.
*/}}
{{- define "neuraltrust-platform.firewall.deploy" -}}
{{- if eq (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustguard")) "true" -}}
{{- $fw := default dict (default dict .Values.global).firewall -}}
{{- $deploy := false -}}
{{- if and (hasKey $fw "deploy") (not (kindIs "invalid" $fw.deploy)) -}}{{- $deploy = $fw.deploy -}}{{- end -}}
{{- if $deploy -}}true{{- end -}}
{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.firewall.external" -}}
{{- if and (eq (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustguard")) "true") (ne (include "neuraltrust-platform.firewall.deploy" .) "true") -}}true{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.firewall.signingKey" -}}
{{- if eq (include "neuraltrust-platform.firewall.deploy" .) "true" -}}true
{{- else if eq (include "neuraltrust-platform.firewall.external" .) "true" -}}
{{- $global := default dict .Values.global -}}
{{- $fw := default dict $global.firewall -}}
{{- $shared := (default dict (default dict $global.platformSecret).existingSecret).name -}}
{{- if and $fw.baseURL (or (default dict $fw.existingSecret).name $shared) -}}true{{- end -}}
{{- end -}}
{{- end }}

{{/*
Firewall gateway base URL for TrustGuard and TrustGate complexity scoring: the
in-release `firewall` Service when deployed, global.firewall.baseURL when
external, empty when hosted (the FIREWALL_JWT carries it) or TrustGuard is off.
*/}}
{{- define "neuraltrust-platform.firewall.baseURL" -}}
{{- if eq (include "neuraltrust-platform.firewall.deploy" .) "true" -}}
{{- printf "http://firewall.%s.svc.cluster.local" .Release.Namespace -}}
{{- else if eq (include "neuraltrust-platform.firewall.external" .) "true" -}}
{{- (default dict (default dict .Values.global).firewall).baseURL | default "" | toString | trimSuffix "/" -}}
{{- end -}}
{{- end }}

{{/*
Operator Secret carrying an external firewall's JWT_SECRET. Name is empty unless
the firewall is external and global.firewall.existingSecret.name is set; callers
then keep their in-release source.
*/}}
{{- define "neuraltrust-platform.firewall.externalSecretName" -}}
{{- if eq (include "neuraltrust-platform.firewall.external" .) "true" -}}
{{- (default dict (default dict (default dict .Values.global).firewall).existingSecret).name | default "" -}}
{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.firewall.externalSecretKey" -}}
{{- (default dict (default dict (default dict .Values.global).firewall).existingSecret).key | default "JWT_SECRET" -}}
{{- end }}

{{/*
Env entry carrying the firewall JWT signing key.
Usage: include "neuraltrust-platform.firewall.secretEnv" (dict "ctx" . "envName" "FIREWALL_SECRET_KEY" "skip" .Values.dataPlane.extraEnv)

External firewall with global.firewall.existingSecret → that Secret. Otherwise
exactly the shared-Secret JWT_SECRET entry platformSecretEnv has always emitted.
Nothing when there is no key to sign with (hosted firewall).
*/}}
{{- define "neuraltrust-platform.firewall.secretEnv" -}}
{{- $ctx := .ctx -}}
{{- if eq (include "neuraltrust-platform.firewall.signingKey" $ctx) "true" -}}
{{- $name := include "neuraltrust-platform.firewall.externalSecretName" $ctx -}}
{{- if $name -}}
{{- $skip := list -}}
{{- range (default list .skip) }}
  {{- if .name }}{{- $skip = append $skip .name }}{{- end }}
{{- end }}
{{- if not (has .envName $skip) }}
- name: {{ .envName }}
  valueFrom:
    secretKeyRef:
      name: {{ $name | quote }}
      key: {{ include "neuraltrust-platform.firewall.externalSecretKey" $ctx | quote }}
{{- end }}
{{- else -}}
{{- include "neuraltrust-platform.platformSecretEnv" (dict "ctx" $ctx "keys" (dict .envName "JWT_SECRET") "skip" .skip) -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
Per-service Postgres IAM resolution (AUT-392).

An explicit `<service>.database.iamAuth` true/false always wins, so mixed-auth
external installs stay expressible and existing `--set …iamAuth=true` overlays
keep working. When the key is unset, inherit global.postgresql.authMode=iam —
but only against a managed Postgres (`deploy=false`); the chart's own Postgres
has no IAM path.
Usage: {{ include "neuraltrust-platform.postgres.iamAuth" (dict "ctx" . "database" .Values.database) }}
*/}}
{{- define "neuraltrust-platform.postgres.iamAuth" -}}
{{- $ctx := .ctx -}}
{{- $db := default dict .database -}}
{{- $globalPg := default dict (default dict $ctx.Values.global).postgresql -}}
{{- if hasKey $db "iamAuth" -}}
  {{- if $db.iamAuth }}true{{- end -}}
{{- else if eq (include "neuraltrust-platform.postgresql.deploy" $ctx) "true" -}}
{{- else if eq ($globalPg.authMode | default "password" | toString | lower) "iam" -}}
true
{{- end -}}
{{- end }}

{{/*
Which cloud mints the short-lived Postgres token: "gcp" | "azure" | "aws".

Derived from `global.gcpIdentity.method` / `global.azureIdentity.method` alone,
deliberately (validate-values refuses both at once). `authMode: iam`
already answers WHETHER a token is used; this answers WHOSE, and the operator
has to configure the identity block for Entra to work at all — so the two facts
cannot disagree. Reading `global.platform` instead would silently flip an
existing `platform: azure` + `authMode: iam` install from AWS to Entra with no
values change, and a separate `authProvider` key would be a third value needing
its own contradiction checks.

An install that needs an Azure identity for something else while its database is
RDS overrides POSTGRES_LOGIN through the service's own `extraEnv`, which the
`skip` machinery in postgresEnv already honours.

Usage: {{ include "neuraltrust-platform.postgres.tokenProvider" . }}
*/}}
{{- define "neuraltrust-platform.postgres.tokenProvider" -}}
{{- $gcp := default dict (default dict .Values.global).gcpIdentity -}}
{{- $azure := default dict (default dict .Values.global).azureIdentity -}}
{{- if $gcp.method | default "" | toString | trim -}}gcp
{{- else if $azure.method | default "" | toString | trim -}}azure
{{- else -}}aws{{- end -}}
{{- end }}

{{/*
POSTGRES_LOGIN for the shared postgresql-secrets Secret:
  "default" — static POSTGRES_PASSWORD
  "aws"     — RDS/Aurora IAM token (AWS SDK default chain, IRSA)
  "azure"   — Entra ID token (azidentity DefaultAzureCredential)
  "gcp"     — Cloud SQL / AlloyDB IAM token (Application Default Credentials)

The caller passes its IAM boolean, which both Secret emitters take from
`neuraltrust-platform.postgresql.iam`.

Usage: {{ include "neuraltrust-platform.postgres.login" (dict "ctx" . "iam" $pgIam) }}
*/}}
{{- define "neuraltrust-platform.postgres.login" -}}
{{- if .iam -}}
{{- include "neuraltrust-platform.postgres.tokenProvider" .ctx -}}
{{- else -}}
default
{{- end -}}
{{- end }}

{{/*
Entra ID credential env for global.azureIdentity, for any token-auth client.
managed-identity names a user-assigned identity; service-principal needs the
full tenant/client/secret triple; workload-identity emits nothing (see
postgres.cloudAuthEnv below). `skip` takes the component's extraEnv.
Usage: {{ include "neuraltrust-platform.azureIdentity.env" (dict "ctx" . "skip" .Values.extraEnv) }}
*/}}
{{- define "neuraltrust-platform.azureIdentity.env" -}}
{{- $azure := default dict (default dict .ctx.Values.global).azureIdentity -}}
{{- $skip := list -}}
{{- range $e := (default list .skip) -}}{{- $skip = append $skip $e.name -}}{{- end -}}
{{- $method := $azure.method | default "" | toString | trim -}}
{{- $clientId := $azure.clientId | default "" | toString -}}
{{- if and (eq $method "managed-identity") $clientId (not (has "AZURE_CLIENT_ID" $skip)) }}
{{- /* Selects which user-assigned identity IMDS should present; omitted for the
       system-assigned identity, which needs no hint. */}}
- name: AZURE_CLIENT_ID
  value: {{ $clientId | quote }}
{{- end }}
{{- if eq $method "service-principal" }}
{{- $secret := default dict $azure.clientSecret -}}
{{- if not (has "AZURE_TENANT_ID" $skip) }}
- name: AZURE_TENANT_ID
  value: {{ $azure.tenantId | default "" | quote }}
{{- end }}
{{- if not (has "AZURE_CLIENT_ID" $skip) }}
- name: AZURE_CLIENT_ID
  value: {{ $clientId | quote }}
{{- end }}
{{- if not (has "AZURE_CLIENT_SECRET" $skip) }}
{{- /* Required, not optional: a wrong key must stop the pod with
       CreateContainerConfigError rather than let it reach Entra with no
       credential and fall through to another link in the chain. */}}
- name: AZURE_CLIENT_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ $secret.name | default "" | quote }}
      key: {{ $secret.key | default "AZURE_CLIENT_SECRET" | quote }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Cloud credential env for a Postgres token-auth client, beside postgresEnv.

Hybrid delivered no region or identity env at all, so an AWS IAM install there
depended on node-level AWS_REGION — the binaries hand the token request to the
SDK, which fails with "aws region is required" when the default chain resolves
nothing, and IRSA supplies a role and a token file but never a region.

For workload identity the chart emits NO credential env: the AKS webhook injects
AZURE_CLIENT_ID, AZURE_TENANT_ID, AZURE_FEDERATED_TOKEN_FILE and the projected
volume, and only for names the container has not already declared — so a
chart-set value would win over the ServiceAccount annotation and become a second
source of truth. It also keeps EnvironmentCredential, which sits ahead of
WorkloadIdentityCredential in the chain, from ever constructing.

`skip` takes the component's extraEnv: emitting a name the override also sets
leaves two entries under one name, which is the $setElementOrder strategic-merge
failure that breaks the next helm upgrade.

`scopeVar` names the scope variable, because the runtimes spell it
differently: the gateways and TrustGuard read DB_AZURE_SCOPE, while DataAgent
and data-plane-api read POSTGRES_AZURE_SCOPE alongside their other POSTGRES_*
names.

Hybrid-only, gated here rather than at each call site so it cannot be forgotten:
external mode already publishes AWS_REGION through the service env ConfigMap, and
a second explicit entry would shadow it from a different source of truth.

Usage: {{ include "neuraltrust-platform.postgres.cloudAuthEnv" (dict "ctx" . "skip" .Values.dataPlane.extraEnv) }}
*/}}
{{- define "neuraltrust-platform.postgres.cloudAuthEnv" -}}
{{- $ctx := .ctx -}}
{{- if eq (include "neuraltrust-platform.isHybrid" $ctx) "true" -}}
{{- if eq (include "neuraltrust-platform.postgresRequired" $ctx) "true" -}}
{{- if eq (include "neuraltrust-platform.postgres.iamAuth" (dict "ctx" $ctx "database" dict)) "true" -}}
{{- $globalPg := default dict (default dict $ctx.Values.global).postgresql -}}
{{- $skip := list -}}
{{- range $e := (default list .skip) -}}{{- $skip = append $skip $e.name -}}{{- end -}}
{{- if eq (include "neuraltrust-platform.postgres.tokenProvider" $ctx) "azure" -}}
{{- include "neuraltrust-platform.azureIdentity.env" (dict "ctx" $ctx "skip" .skip) }}
{{- $scopeVar := .scopeVar | default "DB_AZURE_SCOPE" -}}
{{- with $globalPg.azureScope | default "" | toString | trim }}
{{- if not (has $scopeVar $skip) }}
- name: {{ $scopeVar }}
  value: {{ . | quote }}
{{- end }}
{{- end }}
{{- else if eq (include "neuraltrust-platform.postgres.tokenProvider" $ctx) "aws" -}}
{{- with $globalPg.awsRegion | default "" | toString | trim }}
{{- if not (has "AWS_REGION" $skip) }}
- name: AWS_REGION
  value: {{ . | quote }}
{{- end }}
{{- end }}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Operator pod labels and annotations.

Every pod template the chart renders takes the same layers, later winning:

  1. global.podLabels / global.podAnnotations
  2. the component's own map (`local`): `<subchart>.podLabels` for a subchart,
     `global.postgresql.*`, `global.redis.*`, `global.observability.collector.*`
  3. global.jobs.podLabels / global.jobs.podAnnotations, on Job and CronJob pods
     only (`job: true`) — e.g. `sidecar.istio.io/inject: "false"`, so a Job a
     sidecar would keep running can still complete
  4. keys the chart sets itself, which always win

They land on `spec.template.metadata` only, never on a selector, so setting or
changing them rolls the pods and never touches the immutable `spec.selector`.
Keys a selector or the chart owns are refused by
neuraltrust-platform.podMetadata.validate and dropped here as well, so a path the
validator does not list still cannot break a selector.

Values are rendered as strings: a label or annotation value is always a string,
and an unquoted `true` or `8080` would otherwise be rejected by the API server.
*/}}
{{- define "neuraltrust-platform.podMetadata.reservedLabel" -}}
{{- $k := . | toString -}}
{{- if or (hasPrefix "app.kubernetes.io/" $k) (hasPrefix "helm.sh/" $k) (has $k (list "app" "plane" "azure.workload.identity/use")) -}}true{{- end -}}
{{- end -}}

{{- define "neuraltrust-platform.podMetadata.reservedAnnotation" -}}
{{- if hasPrefix "checksum/" (. | toString) -}}true{{- end -}}
{{- end -}}

{{- /* Merged operator map for one pod, as `key: "value"` lines. Args: ctx, key
       ("podLabels" | "podAnnotations"), local, job, managed (keys to drop). */ -}}
{{- define "neuraltrust-platform.podMetadata.render" -}}
{{- $global := default dict .ctx.Values.global -}}
{{- $jobs := default dict $global.jobs -}}
{{- $out := deepCopy (default dict (index $global .key)) -}}
{{- $out = mergeOverwrite $out (deepCopy (default dict .local)) -}}
{{- if .job -}}
{{- $out = mergeOverwrite $out (deepCopy (default dict (index $jobs .key))) -}}
{{- end -}}
{{- $reserved := ternary "neuraltrust-platform.podMetadata.reservedLabel" "neuraltrust-platform.podMetadata.reservedAnnotation" (eq .key "podLabels") -}}
{{- $lines := list -}}
{{- range $k, $v := $out -}}
{{- if and (not (include $reserved $k)) (not (has $k (default list $.managed))) -}}
{{- $lines = append $lines (printf "%s: %s" ($k | quote) ($v | toString | quote)) -}}
{{- end -}}
{{- end -}}
{{- join "\n" $lines -}}
{{- end -}}

{{/*
Pod labels a workload carries beyond its chart labels: the operator layers above,
then the Azure Workload Identity marker.

The AKS mutating webhook keys off that marker on the POD plus the client-id
annotation on the ServiceAccount; with the label missing it never fires and
nothing is injected, silently. Not gated on `applyGlobally`: the label and the
annotation are independent halves of one mechanism, so an operator wiring
per-service identities by hand would otherwise get annotated ServiceAccounts and
no label. A label on a pod whose ServiceAccount carries no annotation is a
harmless no-op. `identity: false` leaves the marker out, for a workload that
uses an Azure identity only under its own condition.

Usage: {{- with include "neuraltrust-platform.podLabels" (dict "ctx" . "local" .Values.podLabels) }}
         {{- . | nindent 8 }}
       {{- end }}
*/}}
{{- define "neuraltrust-platform.podLabels" -}}
{{- $lines := list -}}
{{- with include "neuraltrust-platform.podMetadata.render" (dict "ctx" .ctx "key" "podLabels" "local" .local "job" .job) -}}
{{- $lines = append $lines . -}}
{{- end -}}
{{- $identity := true -}}
{{- if hasKey . "identity" -}}{{- $identity = .identity -}}{{- end -}}
{{- $azure := default dict (default dict .ctx.Values.global).azureIdentity -}}
{{- if and $identity (eq ($azure.method | default "" | toString | trim) "workload-identity") -}}
{{- $lines = append $lines "azure.workload.identity/use: \"true\"" -}}
{{- end -}}
{{- join "\n" $lines -}}
{{- end -}}

{{/*
Operator pod annotations (layers above). `managed` lists annotation keys the
template emits itself, so the chart's value wins and no key appears twice.

Usage: {{- with include "neuraltrust-platform.podAnnotations" (dict "ctx" . "local" .Values.podAnnotations) }}
         {{- . | nindent 8 }}
       {{- end }}
*/}}
{{- define "neuraltrust-platform.podAnnotations" -}}
{{- include "neuraltrust-platform.podMetadata.render" (dict "ctx" .ctx "key" "podAnnotations" "local" .local "job" .job "managed" .managed) -}}
{{- end -}}

{{/*
Fail the render on an operator pod label or annotation the chart owns, naming the
values path. Called from validate-values.yaml over every map the chart reads.
*/}}
{{- define "neuraltrust-platform.podMetadata.validate" -}}
{{- $ctx := . -}}
{{- $global := default dict $ctx.Values.global -}}
{{- $maps := list
  (list "global" $global)
  (list "global.jobs" (default dict $global.jobs))
  (list "global.postgresql" (default dict $global.postgresql))
  (list "global.redis" (default dict $global.redis))
  (list "global.observability.collector" (default dict (default dict $global.observability).collector)) -}}
{{- range $sub := list "agentgateway" "trustguard" "alertengine" "datacore" "dataagent" "databridge" "firewall" "clickhouse" "clickstack-ingest-gateway" "clickstack-otel-collector" "control-plane-api" "control-plane-app" "data-plane-api" "watchdog" -}}
{{- $maps = append $maps (list $sub (default dict (index $ctx.Values $sub))) -}}
{{- end -}}
{{- range $root := list "agentgateway" "trustguard" -}}
{{- $maps = append $maps (list (printf "%s.dataagent" $root) (default dict (default dict (index $ctx.Values $root)).dataagent)) -}}
{{- end -}}
{{- range $m := $maps -}}
{{- $path := index $m 0 -}}
{{- $node := index $m 1 -}}
{{- range $k, $_ := (default dict $node.podLabels) -}}
{{- if include "neuraltrust-platform.podMetadata.reservedLabel" $k -}}
{{- fail (printf "%s.podLabels: %q is set by the chart (app.kubernetes.io/*, helm.sh/*, app, plane and azure.workload.identity/use are reserved; some are immutable selectors). Use another key." $path $k) -}}
{{- end -}}
{{- end -}}
{{- range $k, $_ := (default dict $node.podAnnotations) -}}
{{- if include "neuraltrust-platform.podMetadata.reservedAnnotation" $k -}}
{{- fail (printf "%s.podAnnotations: %q is reserved: checksum/* annotations are set by the chart to roll pods on config changes. Use another key." $path $k) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
v2 PostgreSQL connection scalars. Callable from either umbrella or subchart
contexts (subcharts see .Values.global via umbrella merge).
*/}}
{{- define "neuraltrust-platform.v2.hybridPg.host" -}}
{{- $pg := default dict (default dict .Values.global).postgresql -}}
{{- $pg.host | default "control-plane-postgresql" -}}
{{- end }}

{{- define "neuraltrust-platform.v2.hybridPg.port" -}}
{{- $pg := default dict (default dict .Values.global).postgresql -}}
{{- $pg.port | default 5432 -}}
{{- end }}

{{- define "neuraltrust-platform.v2.hybridPg.user" -}}
{{- $pg := default dict (default dict .Values.global).postgresql -}}
{{- $pg.user | default "neuraltrust" -}}
{{- end }}

{{- define "neuraltrust-platform.v2.hybridPg.database" -}}
{{- $pg := default dict (default dict .Values.global).postgresql -}}
{{- $pg.database | default "neuraltrust" -}}
{{- end }}

{{- define "neuraltrust-platform.v2.hybridPg.sslMode" -}}
{{- $pg := default dict (default dict .Values.global).postgresql -}}
{{- $pg.sslMode | default "prefer" -}}
{{- end }}

{{/*
Resolve the Kubernetes Secret name that holds the shared v2 Postgres credential.
When `global.postgresql.existingSecret.name` is set, the chart does NOT render
its own `postgresql-secrets` — every consumer envFrom's that Secret directly.
*/}}
{{- define "neuraltrust-platform.v2.hybridPg.secretName" -}}
{{- $pg := default dict (default dict .Values.global).postgresql -}}
{{- $existing := default dict $pg.existingSecret -}}
{{- $existing.name | default "postgresql-secrets" -}}
{{- end }}

{{/*
"true" when the operator named their own Secret for the shared Postgres
credential (global.postgresql.existingSecret.name). Consumers then reference it
as required, so a missing or misspelt Secret stops the pod with an error naming
it, instead of starting the pod without database settings.
*/}}
{{- define "neuraltrust-platform.v2.hybridPg.operatorSecret" -}}
{{- $pg := default dict (default dict .Values.global).postgresql -}}
{{- if (default dict $pg.existingSecret).name -}}true{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.v2.hybridPg.chartManagedSecret" -}}
{{- $global := default dict .Values.global -}}
{{- $pg := default dict $global.postgresql -}}
{{- $existing := default dict $pg.existingSecret -}}
{{- /* preserveExistingSecrets skips both postgresql-secrets emitters, so the
       live Secret is whatever an earlier release wrote — under the old key
       names. Renaming from POSTGRES_* would resolve nothing, and because these
       refs are optional the loss would be silent: DB_SSL_MODE would vanish and
       the gateways would fall back to their built-in "disable", turning an
       install configured for opportunistic TLS into a plaintext one. Treat the
       Secret as operator-owned instead and keep the envFrom passthrough. */}}
{{- if and (not ($existing.name | default "")) (not $global.preserveExistingSecrets) -}}true{{- end -}}
{{- end }}

{{/*
Explicit Postgres env for one consumer, renamed to the names that consumer reads.

`postgresql-secrets` stores a single canonical POSTGRES_* family. The Go services
read DB_*, so that translation happens here instead of
storing every alias in the Secret and injecting the whole set with envFrom — which
handed each pod eighteen datastore variables to read six, with no manifest showing
which ones it used.

Only valid for the chart-managed Secret. When an operator supplies
global.postgresql.existingSecret the key names in it are theirs, so callers keep
the envFrom passthrough for that case.

Usage: (dict "ctx" $ "skip" .Values.dataPlane.extraEnv)
  skip    env entries that already define these names, so an operator override in
          extraEnv is not duplicated; duplicate env names fail the upgrade patch

SENSIBLE_PG_DSN is no longer injected: TrustGate/TrustGuard telemetry exporters
fall back to the service DatabaseConfig (DB_*) when no dsn_env is set (RUN-1086).
*/}}
{{- define "neuraltrust-platform.postgresEnv" -}}
{{- $ctx := .ctx -}}
{{- if eq (include "neuraltrust-platform.postgresRequired" $ctx) "true" -}}
{{- $secret := include "neuraltrust-platform.v2.hybridPg.secretName" $ctx -}}
{{- /* DB_PASSWORD is handled separately via passwordEnv so passwordSecret
       redirects work in hybrid too. */}}
{{- $map := dict "DB_HOST" "POSTGRES_HOST" "DB_PORT" "POSTGRES_PORT" "DB_USER" "POSTGRES_USER" "DB_NAME" "POSTGRES_DB" "DB_SSL_MODE" "POSTGRES_SSLMODE" -}}
{{- /* POSTGRES_LOGIN is the only IAM switch these services read, and hybrid never
       delivered it: the gateways got it solely from their own subchart flag, so a
       hybrid install against an IAM-authenticated Postgres quietly attempted
       password auth. It resolves to "default" for password installs. */}}
{{- $_ := set $map "POSTGRES_LOGIN" "POSTGRES_LOGIN" -}}
{{- $skip := list -}}
{{- range $e := (default list .skip) -}}{{- $skip = append $skip $e.name -}}{{- end -}}
{{- range $envName, $key := $map }}
{{- if not (has $envName $skip) }}
- name: {{ $envName }}
  valueFrom:
    secretKeyRef:
      name: {{ $secret | quote }}
      key: {{ $key | quote }}
      {{- /* The envFrom this replaces was optional, and installs that deploy a
             gateway without a rendered postgresql-secrets rely on that: a required
             ref would turn a service that fails its own config validation into a
             pod that never starts. */}}
      optional: true
{{- end }}
{{- end }}
{{- if not (has "DB_PASSWORD" $skip) }}
{{- include "neuraltrust-platform.postgresql.passwordEnv" (dict "ctx" $ctx "secret" $secret "envName" "DB_PASSWORD") }}
{{- end }}
{{- end -}}
{{- end -}}

{{/*
Effective DB_USER for a v2 telemetry writer (AgentGateway / TrustGuard).
  - hybrid:   all writers share global.postgresql.user
  - external: the service's own value wins (falling back to the per-service default)
*/}}
{{- define "neuraltrust-platform.v2.writerUser" -}}
{{- if eq (include "neuraltrust-platform.isHybrid" .ctx) "true" -}}
{{- include "neuraltrust-platform.v2.hybridPg.user" .ctx -}}
{{- else -}}
{{- .explicit | default .default -}}
{{- end -}}
{{- end }}

{{/*
v2 Redis connection scalars.
*/}}
{{- define "neuraltrust-platform.v2.hybridRedis.host" -}}
{{- $r := default dict (default dict .Values.global).redis -}}
{{- $r.host | default "redis" -}}
{{- end }}

{{- define "neuraltrust-platform.v2.hybridRedis.port" -}}
{{- $r := default dict (default dict .Values.global).redis -}}
{{- $r.port | default 6379 -}}
{{- end }}

{{- define "neuraltrust-platform.v2.hybridRedis.username" -}}
{{- $r := default dict (default dict .Values.global).redis -}}
{{- $r.username | default "" -}}
{{- end }}

{{- define "neuraltrust-platform.v2.hybridRedis.tls" -}}
{{- $r := default dict (default dict .Values.global).redis -}}
{{- $r.tls | default "" -}}
{{- end }}

{{- define "neuraltrust-platform.v2.hybridRedis.password" -}}
{{- $r := default dict (default dict .Values.global).redis -}}
{{- $r.password | default "" -}}
{{- end }}

{{- define "neuraltrust-platform.v2.hybridRedis.secretName" -}}
{{- $r := default dict (default dict .Values.global).redis -}}
{{- $existing := default dict $r.existingSecret -}}
{{- $existing.name | default "redis-secrets" -}}
{{- end }}

{{- define "neuraltrust-platform.v2.hybridRedis.chartManagedSecret" -}}
{{- $r := default dict (default dict .Values.global).redis -}}
{{- $existing := default dict $r.existingSecret -}}
{{- if not ($existing.name | default "") -}}true{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.v2.hybridRedis.emitSecret" -}}
{{- if eq (include "neuraltrust-platform.v2.hybridRedis.chartManagedSecret" .) "true" -}}true{{- end -}}
{{- end }}

{{/*
Whether the chart-managed `redis-secrets` may keep a password only the live
Secret holds, read back through `lookup`. Not while the secrets generator runs:
that is the GitOps path, where `helm template` cannot `lookup`, so the render
would carry an empty password, a sync would blank the live one, and the
Application would never settle. There the password comes from
global.redis.password or an operator Secret (global.redis.existingSecret), and
the generator Job stops an upgrade that would blank one only the cluster held.
*/}}
{{- define "neuraltrust-platform.v2.hybridRedis.adoptLivePassword" -}}
{{- if ne (include "neuraltrust-platform.secretsGenerator.active" .) "true" -}}true{{- end -}}
{{- end }}

{{/*
`redis-secrets`, when the generator Job must check that the live Secret holds
no password the render would drop: a hybrid, chart-managed Secret, the
generator on, and no global.redis.password. Empty otherwise.
*/}}
{{- define "neuraltrust-platform.v2.hybridRedis.passwordGuard" -}}
{{- $r := default dict (default dict .Values.global).redis -}}
{{- if and (eq (include "neuraltrust-platform.isHybrid" .) "true") (eq (include "neuraltrust-platform.v2.hybridRedis.chartManagedSecret" .) "true") (ne (include "neuraltrust-platform.v2.hybridRedis.adoptLivePassword" .) "true") (eq ($r.password | default "" | toString) "") -}}
redis-secrets
{{- end -}}
{{- end }}

{{/*
Fingerprint of the chart-managed `redis-secrets` payload for AUT-403 checksums.

Subchart Deployments envFrom `redis-secrets`, but `$.Template.BasePath` points at
the subchart so they cannot `include` `templates/platform-secrets.yaml`. This
helper mirrors the Secret's keys from the same `global.redis` inputs (and the
lookup-adopted password) so a Redis host/password change rolls the pods that
read it. Operator `global.redis.existingSecret` is intentionally omitted — the
chart has no content to hash, and that Secret is out of scope for checksum
rollouts.
*/}}
{{- define "neuraltrust-platform.v2.hybridRedis.secretChecksum" -}}
{{- $r := default dict (default dict .Values.global).redis -}}
{{- $host := $r.host | default "redis" -}}
{{- $port := $r.port | default 6379 | toString -}}
{{- $user := $r.username | default "" -}}
{{- $tls := "" -}}
{{- if hasKey $r "tls" }}{{- $tls = $r.tls | toString }}{{- end -}}
{{- $password := "" -}}
{{- if and $r.password (ne ($r.password | toString) "") -}}
  {{- $password = $r.password | toString -}}
{{- else if eq (include "neuraltrust-platform.v2.hybridRedis.adoptLivePassword" .) "true" -}}
  {{- $existing := lookup "v1" "Secret" .Release.Namespace "redis-secrets" -}}
  {{- if and $existing (kindIs "map" $existing) (index $existing "data") (hasKey $existing.data "REDIS_PASSWORD") -}}
    {{- $password = index $existing.data "REDIS_PASSWORD" | b64dec -}}
  {{- end -}}
{{- end -}}
REDIS_HOST={{ $host }}
REDIS_PORT={{ $port }}
REDIS_PASSWORD={{ $password }}
REDIS_USERNAME={{ $user }}
REDIS_TLS={{ $tls }}
{{- end }}

{{/*
Renames the shared Redis TLS flag for TrustGate, which reads REDIS_TLS_ENABLED
while TrustGuard reads REDIS_TLS. `redis-secrets` stores the canonical
REDIS_TLS, so without this the AgentGateway data planes never see the flag and
connect in plaintext to a TLS-only Redis. Emitted only when global.redis.tls is
set, so a subchart-level redis.tls arriving through the ConfigMap still wins
where the global is unset.

Usage: {{- include "neuraltrust-platform.hybridRedisTlsEnv" . | nindent 8 }}
*/}}
{{- define "neuraltrust-platform.hybridRedisTlsEnv" -}}
{{- $redis := default dict (default dict .Values.global).redis -}}
{{- if and (eq (include "neuraltrust-platform.isHybrid" .) "true") ($redis.tls | default "" | toString) -}}
- name: REDIS_TLS_ENABLED
  valueFrom:
    secretKeyRef:
      name: {{ include "neuraltrust-platform.v2.hybridRedis.secretName" . | quote }}
      key: REDIS_TLS
      optional: true
{{- end -}}
{{- end }}

{{/*
Shared TrustGuard client credential Secret name.
*/}}
{{- define "neuraltrust-platform.trustguardClientSecretName" -}}
{{- $ctx := .ctx -}}
{{- $global := default dict $ctx.Values.global -}}
{{- $v2 := default dict $global.v2 -}}
{{- $explicit := $v2.trustguardClientSecretName | default "" -}}
{{- if $explicit -}}
{{- $explicit -}}
{{- else -}}
trustguard-client-credentials
{{- end -}}
{{- end }}

{{/*
Whether this install carries the TrustGuard platform client pair. AgentGateway
presents it to TrustGuard's /v1/token, and AgentGateway only calls a TrustGuard
when both products are on, so with one of them off nobody presents it. A pair
the operator pinned (global.v2.trustguardClientSecret, or their own Secret via
global.v2.trustguardClientSecretName) is honoured regardless, for a client or
server that lives outside this release.
*/}}
{{- define "neuraltrust-platform.trustguardClient.enabled" -}}
{{- $v2 := default dict (default dict .Values.global).v2 -}}
{{- if or
  (and (eq (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustgate")) "true")
       (eq (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustguard")) "true"))
  ($v2.trustguardClientSecret | default "")
  ($v2.trustguardClientSecretName | default "") -}}true{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.trustguardClientEnv" -}}
{{- if eq (include "neuraltrust-platform.trustguardClient.enabled" .ctx) "true" }}
{{- $secretName := include "neuraltrust-platform.trustguardClientSecretName" (dict "ctx" .ctx) }}
{{- /* With the in-cluster generator owning the secret half, the id is plain
       configuration: identical on every render and always paired with a secret,
       so it needs no Secret of its own. */}}
{{- if eq (include "neuraltrust-platform.trustguardClient.generated" .ctx) "true" }}
- name: {{ .idVar }}
  value: {{ (default dict (default dict .ctx.Values.global).v2).trustguardClientId | default "agentgateway-platform" | quote }}
- name: {{ .secretVar }}
  valueFrom:
    secretKeyRef:
      name: {{ include "neuraltrust-platform.secretsGenerator.name" .ctx | quote }}
      key: TRUSTGUARD_CLIENT_SECRET
{{- else }}
- name: {{ .idVar }}
  valueFrom:
    secretKeyRef:
      name: {{ $secretName }}
      key: CLIENT_ID
      optional: true
- name: {{ .secretVar }}
  valueFrom:
    secretKeyRef:
      name: {{ $secretName }}
      key: CLIENT_SECRET
      optional: true
{{- end }}
{{- end }}
{{- end }}

{{/*
ClickHouse is allowed to render only in v2 external.
*/}}
{{- define "neuraltrust-platform.clickhouseAllowed" -}}
{{- if eq (include "neuraltrust-platform.isExternal" .) "true" -}}true{{- end -}}
{{- end }}

{{/*
Product enable flag from the shared global.products contract.
- dataPlane (data-plane-api): positive opt-in in every mode — true only when
  the flag is explicitly true; never in dedicated
- trustgate / trustguard in external / saas: opt-out — on unless the flag is
  explicitly false, so an install that never set global.products still deploys
  both products
- trustgate / trustguard in hybrid: positive opt-in — true only when the flag
  is explicitly true
values.yaml leaves every flag unset for exactly this reason: a `false` default
would switch TrustGate and TrustGuard off in external.
Usage: {{ include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustgate") }}
*/}}
{{- define "neuraltrust-platform.product.enabled" -}}
{{- $products := default dict (default dict .ctx.Values.global).products -}}
{{- $flag := index $products .product -}}
{{- if and (eq .product "dataPlane") (eq (include "neuraltrust-platform.isDedicated" .ctx) "true") -}}
{{- else if eq .product "dataPlane" -}}
{{- if and (kindIs "bool" $flag) $flag -}}true{{- end -}}
{{- else if eq (include "neuraltrust-platform.isExternal" .ctx) "true" -}}
{{- if not (and (kindIs "bool" $flag) (not $flag)) -}}true{{- end -}}
{{- else if $flag -}}
true
{{- end -}}
{{- end }}

{{/*
Map commercial product id → component values root.
trustgate (product) → agentgateway (values); trustguard → trustguard.
Usage: {{ include "neuraltrust-platform.product.valuesRoot" (dict "product" "trustgate") }}
*/}}
{{- define "neuraltrust-platform.product.valuesRoot" -}}
{{- $product := .product | default . -}}
{{- if eq $product "trustgate" -}}agentgateway
{{- else -}}{{ $product }}
{{- end -}}
{{- end }}

{{/*
Primary product for ClickStack egress ownership: TrustGate when enabled,
otherwise TrustGuard.
*/}}
{{- define "neuraltrust-platform.dataagent.primaryProduct" -}}
{{- if eq (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustgate")) "true" -}}
trustgate
{{- else if eq (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustguard")) "true" -}}
trustguard
{{- end -}}
{{- end }}

{{/*
True when a hybrid product slice needs a DataAgent (trustgate or trustguard on).
*/}}
{{- define "neuraltrust-platform.dataagent.required" -}}
{{- if and
  (eq (include "neuraltrust-platform.isHybrid" .) "true")
  (ne (include "neuraltrust-platform.isDedicated" .) "true")
  (or
    (eq (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustgate")) "true")
    (eq (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustguard")) "true")
  )
-}}true{{- end -}}
{{- end }}

{{/*
Nested enrolment helpers for a product dataagent block.
Usage: (dict "cfg" $merged)
*/}}
{{- define "neuraltrust-platform.dataagent.cfg.enrolment.token" -}}
{{- $enrolment := default dict .cfg.enrolment -}}
{{- $enrolment.token | default "" -}}
{{- end }}

{{- define "neuraltrust-platform.dataagent.cfg.enrolment.existingSecretName" -}}
{{- $enrolment := default dict .cfg.enrolment -}}
{{- $existing := default dict $enrolment.existingSecret -}}
{{- $existing.name | default "" -}}
{{- end }}

{{/*
Merged values for one DataAgent instance.
Usage: {{ include "neuraltrust-platform.dataagent.instanceValues" (dict "ctx" $ "product" "trustgate") }}
*/}}
{{- define "neuraltrust-platform.dataagent.instanceValues" -}}
{{- $root := .ctx -}}
{{- $product := .product -}}
{{- $valuesKey := include "neuraltrust-platform.product.valuesRoot" (dict "product" $product) -}}
{{- $productRoot := default dict (index $root.Values $valuesKey) -}}
{{- $nested := default dict $productRoot.dataagent -}}
{{- $primary := include "neuraltrust-platform.dataagent.primaryProduct" $root -}}
{{- /* Helm coalesces the library chart defaults into .Values.dataagent. */ -}}
{{- $merged := mergeOverwrite (deepCopy (default dict $root.Values.dataagent)) $nested -}}
{{- $fullname := "dataagent" -}}
{{- if eq $product "trustguard" -}}{{- $fullname = "dataagent-trustguard" -}}{{- end -}}
{{- $_ := set $merged "fullnameOverride" $fullname -}}
{{- $sa := default dict $merged.serviceAccount -}}
{{- $_ := set $sa "name" $fullname -}}
{{- $_ := set $merged "serviceAccount" $sa -}}
{{- $_ := set $merged "product" $product -}}
{{- $_ := set $merged "egressPrimary" (and (eq $product $primary) (eq (include "neuraltrust-platform.clickstackHybridEnabled" $root) "true")) -}}
{{- $_ := set $merged "global" (default dict $root.Values.global) -}}
{{- $store := default dict $merged.store -}}
{{- $backend := $store.backend | default "" | toString | lower -}}
{{- if not $backend -}}
  {{- if eq (include "neuraltrust-platform.telemetry.raw" $root) "remote" -}}
    {{- $backend = "none" -}}
  {{- else -}}
    {{- $backend = "postgres" -}}
  {{- end -}}
{{- end -}}
{{- $_ := set $store "backend" $backend -}}
{{- $_ := set $merged "store" $store -}}
{{- toYaml $merged -}}
{{- end }}

{{/*
Credential readiness for a merged instance cfg (dict "ctx" $ "cfg" $merged).
*/}}
{{- define "neuraltrust-platform.dataagent.cfgReady" -}}
{{- $root := .ctx -}}
{{- $cfg := .cfg -}}
{{- $token := include "neuraltrust-platform.dataagent.cfg.enrolment.token" (dict "cfg" $cfg) -}}
{{- $existingName := include "neuraltrust-platform.dataagent.cfg.enrolment.existingSecretName" (dict "cfg" $cfg) -}}
{{- /* Decided from values alone, never from the live cluster: `helm template`
       (Argo CD, Flux) cannot `lookup`, so a gate that read live Secrets rendered
       the DataAgent under Helm and dropped it under GitOps, from the same values.
       Where the chart creates no Secrets (preserveExistingSecrets, or
       autoGenerateSecrets off), the operator supplies them, as create-secrets.sh
       does from these same values; the gate then trusts that they exist instead
       of checking. */}}
{{- $dataSecretName := (default dict $cfg.existingSecret).name | default "" -}}
{{- $globalPg := default dict (default dict $root.Values.global).postgresql -}}
{{- $globalPgExisting := default dict $globalPg.existingSecret -}}
{{- $preserve := dig "preserveExistingSecrets" false ($root.Values.global | default dict) -}}
{{- $autoGenerate := eq (include "neuraltrust-platform.autoGenerateSecrets" $root) "true" -}}
{{- $chartGeneratesDatabase := and $autoGenerate (not $preserve) -}}
{{- $operatorSupplies := not $chartGeneratesDatabase -}}
{{- /* existingSecret.name names the operator's shared PostgreSQL Secret; with
       the chart creating no Secrets, the operator supplies postgresql-secrets. */}}
{{- $sharedPgReady := or ($globalPgExisting.name | default "") $operatorSupplies -}}
{{- $pgIam := eq (include "neuraltrust-platform.postgresql.iam" $root) "true" -}}
{{- $fallbackSharedPgReady := and (not $autoGenerate) (not $preserve) (not ($globalPgExisting.name | default "")) (or ($globalPg.password | default "") $pgIam) -}}
{{- /* The enrolment token is in values (the chart renders it, or the operator's
       Secret carries it under the chart's name) or in a Secret the values name. */}}
{{- $tokenReady := or $existingName $token -}}
{{- $hasManagedDatabase := false -}}
{{- $storeBackend := (default dict $cfg.store).backend | default "" | toString | lower -}}
{{- $storeLess := or (eq $storeBackend "none") (eq $storeBackend "memory") -}}
{{/* tenant_id / instance_id live in the enrolment JWT — not Helm values. */}}
{{- if and $tokenReady (or $storeLess $chartGeneratesDatabase $fallbackSharedPgReady $sharedPgReady $dataSecretName $hasManagedDatabase) -}}true{{- end -}}
{{- end }}

{{/*
Whether a product's DataAgent should render.
Usage: (dict "ctx" $ "product" "trustgate")
*/}}
{{- define "neuraltrust-platform.dataagent.instanceEnabled" -}}
{{- $root := .ctx -}}
{{- $product := .product -}}
{{- if ne (include "neuraltrust-platform.isHybrid" $root) "true" -}}
{{- else if eq (include "neuraltrust-platform.isDedicated" $root) "true" -}}
{{- else if ne (include "neuraltrust-platform.product.enabled" (dict "ctx" $root "product" $product)) "true" -}}
{{- else -}}
  {{- $vals := include "neuraltrust-platform.dataagent.instanceValues" (dict "ctx" $root "product" $product) | fromYaml -}}
  {{- if eq (include "neuraltrust-platform.dataagent.cfgReady" (dict "ctx" $root "cfg" $vals)) "true" -}}true{{- end -}}
{{- end -}}
{{- end }}

{{/*
Any product DataAgent enabled (hybrid).
*/}}
{{- define "neuraltrust-platform.dataagentEnabled" -}}
{{- if or
  (eq (include "neuraltrust-platform.dataagent.instanceEnabled" (dict "ctx" . "product" "trustgate")) "true")
  (eq (include "neuraltrust-platform.dataagent.instanceEnabled" (dict "ctx" . "product" "trustguard")) "true")
-}}true{{- end -}}
{{- end }}

{{/*
data-plane-api SQL backend and enablement helpers. In v2 the shim is always
enabled when its own dataPlane.enabled + api.enabled are true and the SQL
backend is resolvable. Postgres backend is default in hybrid; ClickHouse
backend requires an external (dotted) ClickHouse host.
*/}}
{{- define "neuraltrust-platform.dataPlane.components" -}}
{{- $root := include "neuraltrust-platform.dataPlaneValues" . | fromYaml }}
{{- $rootComp := default dict (default dict $root.dataPlane).components }}
{{- $subComp := default dict (default dict .Values.dataPlane).components }}
{{- $comp := $rootComp }}
{{- if not $comp }}{{- $comp = $subComp }}{{- end }}
{{- default dict $comp | toYaml }}
{{- end }}

{{- define "neuraltrust-platform.dataPlaneApi.sqlBackend" -}}
{{- $comp := include "neuraltrust-platform.dataPlane.components" . | fromYaml }}
{{- $api := default dict $comp.api }}
{{- $db := default dict $api.database }}
{{- $backend := $db.backend | default "" | toString | lower }}
{{- $ch := default dict $comp.clickhouse }}
{{- $chHost := $ch.host | default "clickhouse" }}
{{- $chDotted := contains "." $chHost }}
{{- $isHybrid := eq (include "neuraltrust-platform.isHybrid" .) "true" }}
{{- if or (eq $backend "postgres") (eq $backend "postgresql") -}}
postgres
{{- else if eq $backend "clickhouse" -}}
clickhouse
{{- else if $isHybrid -}}
{{- if $chDotted -}}clickhouse{{- else -}}postgres{{- end -}}
{{- else -}}
clickhouse
{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.dataPlaneApiV2.enabled" -}}
{{- if ne (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "dataPlane")) "true" -}}
{{- else -}}
{{- $dp := default dict .Values.dataPlane }}
{{- $dpOn := true }}{{- if hasKey $dp "enabled" }}{{- $dpOn = $dp.enabled }}{{- end }}
{{- $components := default dict $dp.components }}
{{- $api := default dict $components.api }}
{{- $apiOn := true }}{{- if hasKey $api "enabled" }}{{- $apiOn = $api.enabled }}{{- end }}
{{- $backend := include "neuraltrust-platform.dataPlaneApi.sqlBackend" . }}
{{- $render := false }}
{{- if eq $backend "postgres" }}
{{- $render = true }}
{{- else }}
{{- if eq (include "neuraltrust-platform.isHybrid" .) "true" }}
{{- $ch := default dict $components.clickhouse }}
{{- $chHost := $ch.host | default "clickhouse" }}
{{- if contains "." $chHost }}{{- $render = true }}{{- end }}
{{- else }}
{{- $render = true }}
{{- end }}
{{- end }}
{{- if and $dpOn $apiOn $render }}true{{- end }}
{{- end -}}
{{- end }}

{{/*
data-plane-api evaluation-progress cache config accessor.
*/}}
{{- define "neuraltrust-platform.dataPlaneApi.redisConfig" -}}
{{- $root := include "neuraltrust-platform.dataPlaneValues" . | fromYaml }}
{{- $rootApi := default dict (default dict (default dict $root.dataPlane).components).api }}
{{- $sub := default dict .Values.dataPlane }}
{{- $subApi := default dict (default dict $sub.components).api }}
{{- $cfg := $rootApi.redis }}
{{- if not $cfg }}{{- $cfg = $subApi.redis }}{{- end }}
{{- default dict $cfg | toYaml }}
{{- end }}

{{- define "neuraltrust-platform.dataPlaneApi.redisBackend" -}}
{{- $cfg := include "neuraltrust-platform.dataPlaneApi.redisConfig" . | fromYaml }}
{{- if $cfg.backend -}}
{{- if not (eq ($cfg.backend | toString) "redis") -}}
{{- fail "data-plane-api.dataPlane.components.api.redis.backend must be \"redis\"" -}}
{{- end -}}
{{- $cfg.backend -}}
{{- else -}}
redis
{{- end -}}
{{- end -}}

{{/*
Prisma `connection_limit` for the generated Postgres DSN.

Each app pod opens up to this many connections, so it multiplies with
replicas against the server's max_connections. A shared or small Postgres
needs this tunable. Prefer `global.postgresql.connectionLimit`, else 15.
*/}}
{{- define "neuraltrust-platform.postgresql.connectionLimit" -}}
{{- $globalPg := default dict (default dict .Values.global).postgresql -}}
{{- if and (hasKey $globalPg "connectionLimit") (ne ($globalPg.connectionLimit | toString) "") -}}
{{- $globalPg.connectionLimit | toString -}}
{{- else -}}
15
{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.dataPlaneApi.redisUrl" -}}
{{- if eq (include "neuraltrust-platform.dataPlaneApi.redisBackend" .) "redis" }}
{{- $cfg := include "neuraltrust-platform.dataPlaneApi.redisConfig" . | fromYaml }}
{{- $global := default dict .Values.global }}
{{- $globalRedis := default dict $global.redis }}
{{- $host := $cfg.host | default $globalRedis.host | default "redis" }}
{{- $port := $cfg.port | default $globalRedis.port | default 6379 }}
{{- $db := $cfg.db | default "0" }}
{{- $tls := $cfg.tls | default $globalRedis.tls | default "" }}
{{- /* Either token login (ElastiCache via api.redis.iamAuth, GCP via
       global.redis.authMode) carries no credential in the URL and needs TLS. */}}
{{- $iamAuth := or ($cfg.iamAuth | default false) (eq (include "neuraltrust-platform.redis.gcpIam" .) "true") }}
{{- $scheme := "redis" }}
{{- if or $iamAuth (eq ($tls | toString) "true") }}{{- $scheme = "rediss" }}{{- end }}
{{- $authority := "" }}
{{- if not $iamAuth }}
  {{- $user := $cfg.username | default $globalRedis.username | default "" }}
  {{- $pw := $cfg.password | default $globalRedis.password | default "" }}
  {{- if $user }}
    {{- $authority = printf "%s:%s@" ($user | urlquery) ($pw | urlquery) }}
  {{- else if $pw }}
    {{- $authority = printf ":%s@" ($pw | urlquery) }}
  {{- end }}
{{- end }}
{{- printf "%s://%s%s:%v/%s" $scheme $authority $host $port $db -}}
{{- end }}
{{- end -}}

{{/*
Whether the composed data-plane-api REDIS_URL carries a password. Only then is it
a credential that belongs in data-plane-jwt-secret; otherwise (passwordless or a
token login) it is configuration and the Deployment sets it as a plain value.
*/}}
{{- define "neuraltrust-platform.dataPlaneApi.redisUrlHasPassword" -}}
{{- if eq (include "neuraltrust-platform.dataPlaneApi.redisBackend" .) "redis" }}
{{- $cfg := include "neuraltrust-platform.dataPlaneApi.redisConfig" . | fromYaml }}
{{- $globalRedis := default dict (default dict .Values.global).redis }}
{{- $iamAuth := or ($cfg.iamAuth | default false) (eq (include "neuraltrust-platform.redis.gcpIam" .) "true") }}
{{- if and (not $iamAuth) ($cfg.password | default $globalRedis.password | default "") -}}true{{- end -}}
{{- end }}
{{- end -}}

{{- define "neuraltrust-platform.dataPlaneApi.postgresConfig" -}}
{{- $comp := include "neuraltrust-platform.dataPlane.components" . | fromYaml }}
{{- $api := default dict $comp.api }}
{{- $db := default dict $api.database }}
{{- default dict $db.postgresql | toYaml }}
{{- end }}

{{- define "neuraltrust-platform.dataPlaneApi.postgresSchema" -}}
{{- $pg := include "neuraltrust-platform.dataPlaneApi.postgresConfig" . | fromYaml }}
{{- $schema := $pg.schema | default "public" }}
{{- if not (regexMatch "^[a-z_][a-z0-9_]*$" $schema) }}
{{- fail "data-plane-api PostgreSQL schema must be a lowercase SQL identifier" }}
{{- end }}
{{- $schema }}
{{- end }}

{{/*
Whether data-plane-api connects with the install's shared Postgres credential:
the chart's own `postgresql-secrets` (or the Secret `global.postgresql.existingSecret`
names in its place) under the default password key. An operator who points
`api.database.postgresql.existingSecret` at a Secret of their own has given
data-plane-api a separate login, so the global IAM and sslMode settings are left
alone for it.
*/}}
{{- define "neuraltrust-platform.dataPlaneApi.postgresShared" -}}
{{- $pg := include "neuraltrust-platform.dataPlaneApi.postgresConfig" . | fromYaml }}
{{- $es := default dict $pg.existingSecret }}
{{- $secretName := $es.name | default "postgresql-secrets" }}
{{- $passwordKey := (default dict $es.keys).password | default "POSTGRES_PASSWORD" }}
{{- $sharedNames := list "postgresql-secrets" (include "neuraltrust-platform.v2.hybridPg.secretName" .) }}
{{- if and (has $secretName $sharedNames) (eq $passwordKey "POSTGRES_PASSWORD") -}}true{{- end -}}
{{- end }}

{{/*
data-plane-api's token login: "aws" (RDS IAM), "azure" (Entra ID) or "gcp"
(Cloud SQL / AlloyDB IAM), else "" for a password login.

global.postgresql.authMode=iam against a managed Postgres, and only while
data-plane-api reads the shared credential: a Secret of the operator's own in
`api.database.postgresql.existingSecret` is a separate password login, so the
global switch is left alone for it. The provider follows
postgres.tokenProvider (the Azure / GCP identity block, else AWS).
Image floors: data-plane-api v1.60.0 for aws; azure and gcp predate it.
*/}}
{{- define "neuraltrust-platform.dataPlaneApi.postgresLogin" -}}
{{- if and
  (eq (include "neuraltrust-platform.postgres.iamAuth" (dict "ctx" . "database" dict)) "true")
  (eq (include "neuraltrust-platform.dataPlaneApi.postgresShared" .) "true")
-}}
{{- include "neuraltrust-platform.postgres.tokenProvider" . -}}
{{- end -}}
{{- end }}

{{/*
data-plane-api's sslMode: its own `api.database.postgresql.sslMode` when set,
verbatim; otherwise global.postgresql.sslMode when it reads the shared
credential, with the same IAM default (`require`) the shared Secret uses;
otherwise `prefer`.

An inherited verify-ca / verify-full is capped at `require` unless a CA bundle
is mounted (global.customCaCert, which sets PGSSLROOTCERT). asyncpg verifies
only against PGSSLROOTCERT or ~/.postgresql/root.crt and, unlike the Go
clients, never falls back to the system store: without one it refuses to
connect at all. `require` keeps the connection encrypted; mount the server's
CA through global.customCaCert to have data-plane-api verify it too.
*/}}
{{- define "neuraltrust-platform.dataPlaneApi.postgresSslMode" -}}
{{- $pg := include "neuraltrust-platform.dataPlaneApi.postgresConfig" . | fromYaml }}
{{- $globalPg := default dict (default dict .Values.global).postgresql }}
{{- $iam := eq (include "neuraltrust-platform.postgres.iamAuth" (dict "ctx" . "database" dict)) "true" }}
{{- if $pg.sslMode -}}
{{- $pg.sslMode -}}
{{- else if eq (include "neuraltrust-platform.dataPlaneApi.postgresShared" .) "true" -}}
{{- $mode := $globalPg.sslMode | default (ternary "require" "prefer" $iam) | toString -}}
{{- if and (has $mode (list "verify-ca" "verify-full")) (ne (include "neuraltrust-platform.customCaCert.enabled" .) "true") -}}
require
{{- else -}}
{{- $mode -}}
{{- end -}}
{{- else -}}
prefer
{{- end -}}
{{- end }}

{{/*
AWS_REGION for the RDS IAM login, from global.postgresql.awsRegion. The client
signs the token for an explicit region and refuses to start without one, and
IRSA supplies a role but no region. data-plane-api has no env ConfigMap, so this
is emitted in every mode, not only in hybrid as postgres.cloudAuthEnv is. `skip`
takes the container's extraEnv, so an operator-set AWS_REGION is never duplicated.
Usage: {{ include "neuraltrust-platform.dataPlaneApi.awsRegionEnv" (dict "ctx" . "skip" $api.extraEnv) }}
*/}}
{{- define "neuraltrust-platform.dataPlaneApi.awsRegionEnv" -}}
{{- if eq (include "neuraltrust-platform.dataPlaneApi.postgresLogin" .ctx) "aws" -}}
{{- $skip := list -}}
{{- range $e := (default list .skip) -}}{{- $skip = append $skip $e.name -}}{{- end -}}
{{- $globalPg := default dict (default dict .ctx.Values.global).postgresql -}}
{{- with $globalPg.awsRegion | default "" | toString | trim }}
{{- if not (has "AWS_REGION" $skip) }}
- name: AWS_REGION
  value: {{ . | quote }}
{{- end }}
{{- end }}
{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.dataPlaneApi.postgresEnv" -}}
{{- $pg := include "neuraltrust-platform.dataPlaneApi.postgresConfig" . | fromYaml }}
{{- $es := default dict $pg.existingSecret }}
{{- $secretName := $es.name | default "postgresql-secrets" }}
{{- /* global.postgresql.existingSecret replaces postgresql-secrets, which the chart
       then never renders. Follow it, as DataAgent does: that Secret carries the
       canonical POSTGRES_* family, so the keys below still resolve and a missing
       one stops the pod by name instead of pointing at a Secret nobody creates. */}}
{{- if eq $secretName "postgresql-secrets" }}
{{- $secretName = include "neuraltrust-platform.v2.hybridPg.secretName" . }}
{{- end }}
{{- $keys := default dict $es.keys }}
{{- $hostKey := $keys.host | default "POSTGRES_HOST" }}
{{- $portKey := $keys.port | default "POSTGRES_PORT" }}
{{- $userKey := $keys.user | default "POSTGRES_USER" }}
{{- $passwordKey := $keys.password | default "POSTGRES_PASSWORD" }}
{{- $databaseKey := $keys.database | default "POSTGRES_DB" }}
{{- $login := include "neuraltrust-platform.dataPlaneApi.postgresLogin" . }}
{{- $sslMode := include "neuraltrust-platform.dataPlaneApi.postgresSslMode" . }}
- name: SQL_DATABASE
  value: "postgres"
- name: POSTGRES_HOST
{{- if $pg.host }}
  value: {{ $pg.host | quote }}
{{- else }}
  valueFrom:
    secretKeyRef:
      name: {{ $secretName | quote }}
      key: {{ $hostKey | quote }}
{{- end }}
- name: POSTGRES_PORT
{{- if $pg.port }}
  value: {{ $pg.port | quote }}
{{- else }}
  valueFrom:
    secretKeyRef:
      name: {{ $secretName | quote }}
      key: {{ $portKey | quote }}
{{- end }}
- name: POSTGRES_USER
{{- if $pg.user }}
  value: {{ $pg.user | quote }}
{{- else }}
  valueFrom:
    secretKeyRef:
      name: {{ $secretName | quote }}
      key: {{ $userKey | quote }}
{{- end }}
- name: POSTGRES_DATABASE
{{- if $pg.database }}
  value: {{ $pg.database | quote }}
{{- else }}
  valueFrom:
    secretKeyRef:
      name: {{ $secretName | quote }}
      key: {{ $databaseKey | quote }}
{{- end }}
{{- /* Reading the chart's own Secret with the default key means connecting as the
       control-plane role, so the password has to follow wherever that role's
       password lives (global.postgresql.passwordSecret). A redirected Secret or a
       renamed key is the operator's own wiring and is left alone. Both default to
       the chart's own names here rather than to empty, so they have to be compared
       rather than just tested.
       A token login reads no password, and an IAM install's shared Secret
       carries an empty one, so no reference is emitted at all. */}}
{{- if $login }}
{{- else if or (ne $secretName "postgresql-secrets") (ne $passwordKey "POSTGRES_PASSWORD") }}
- name: POSTGRES_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ $secretName | quote }}
      key: {{ $passwordKey | quote }}
{{- else }}
{{ include "neuraltrust-platform.postgresql.passwordEnv" (dict "ctx" . "secret" $secretName "optional" false) }}
{{- end }}
- name: POSTGRES_SCHEMA
  value: {{ include "neuraltrust-platform.dataPlaneApi.postgresSchema" . | quote }}
- name: PGSSLMODE
  value: {{ $sslMode | quote }}
{{- /* Token logins. A token login passes its own TLS mode to the driver, so
       PGSSLMODE is not consulted and the client falls back to "require":
       POSTGRES_SSL carries the resolved mode through, and is what the
       evaluation Jobs inherit. A mode weaker than require is left out.
       Entra ID uses POSTGRES_AUTH_MODE=azure_ad, a literal and NOT the
       postgresql-secrets key of the same name: that key carries
       "iam"/"password" for the Next.js app, while this service's enum is
       "azure_ad"/"password" and it raises at boot on anything else. The scope
       and the credential env come from postgres.cloudAuthEnv, which the api and
       postgres-migrations containers include next to this helper. */}}
{{- if eq $login "azure" }}
- name: POSTGRES_AUTH_MODE
  value: "azure_ad"
{{- else if $login }}
- name: POSTGRES_LOGIN
  value: {{ $login | quote }}
{{- end }}
{{- if and $login (has $sslMode (list "require" "verify-ca" "verify-full")) }}
- name: POSTGRES_SSL
  value: {{ $sslMode | quote }}
{{- end }}
{{- end -}}

{{/*
Resolve the base domain for URL generation.
*/}}
{{- define "neuraltrust-platform.domain" -}}
{{- $global := default dict .Values.global }}
{{- $global.domain | default "" }}
{{- end }}

{{/*
Ingress helpers.
*/}}
{{- define "neuraltrust-platform.ingress.host" -}}
{{- $explicit := .host | default "" }}
{{- if $explicit }}
{{- $explicit }}
{{- else }}
  {{- $global := default dict .global }}
  {{- $domain := $global.domain | default "" }}
  {{- $prefix := .prefix | default "" }}
  {{- if and $domain $prefix }}
{{- printf "%s.%s" $prefix $domain }}
  {{- end }}
{{- end }}
{{- end }}

{{/*
The platform the chart renders for: global.platform when set, otherwise detected.

Empty (the default) means auto: "gcp" when the cluster serves GKE's
BackendConfig API, else "kubernetes" (portable Ingress, no cloud objects). A
live `helm install` / `helm upgrade`, Argo CD and Flux all pass the cluster's
API versions, so a GKE install that never set platform keeps its BackendConfig,
NEG annotations and gce Ingress, while any other cluster stops failing on the
missing CRD. An offline `helm template` sees no GKE API and renders
"kubernetes"; set global.platform: gcp there.

`ctx` is the root (or subchart) context, for .Capabilities. Helpers that are
handed only `global` pass it through as `ctx`; without one, auto resolves to
"kubernetes".
Usage: {{ include "neuraltrust-platform.platform" (dict "global" .Values.global "ctx" $) }}
*/}}
{{- define "neuraltrust-platform.platform" -}}
{{- $explicit := (default dict .global).platform | default "" | toString | trim -}}
{{- if $explicit -}}
{{- $explicit -}}
{{- else if and .ctx (.ctx.Capabilities.APIVersions.Has "cloud.google.com/v1/BackendConfig") -}}
gcp
{{- else -}}
kubernetes
{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.ingress.provider" -}}
{{- $global := default dict .Values.global }}
{{- $globalIngress := default dict $global.ingress }}
{{- $platform := include "neuraltrust-platform.platform" (dict "global" $global "ctx" .) }}
{{- if $globalIngress.provider }}
  {{- $globalIngress.provider }}
{{- else if eq $platform "aws" }}
  {{- "aws" }}
{{- else if eq $platform "gcp" }}
  {{- "gcp" }}
{{- else if eq $platform "azure" }}
  {{- "azure" }}
{{- else if eq $platform "openshift" }}
  {{- "openshift" }}
{{- else }}
  {{- "none" }}
{{- end }}
{{- end }}

{{- define "neuraltrust-platform.ingress.className" -}}
{{- $local := .local }}
{{- $globalIngress := default dict (default dict .global).ingress }}
{{- $global := default dict .global }}
{{- $platform := include "neuraltrust-platform.platform" (dict "global" $global "ctx" .ctx) }}
{{- $provider := $globalIngress.provider | default "" }}
{{- if not $provider }}
  {{- if eq $platform "aws" }}{{ $provider = "aws" }}
  {{- else if eq $platform "gcp" }}{{ $provider = "gcp" }}
  {{- else if eq $platform "azure" }}{{ $provider = "azure" }}
  {{- else if eq $platform "openshift" }}{{ $provider = "openshift" }}
  {{- else }}{{ $provider = "none" }}
  {{- end }}
{{- end }}
{{- if $local }}
  {{- $local }}
{{- else if $globalIngress.className }}
  {{- $globalIngress.className }}
{{- else if eq $provider "aws" }}
  {{- "alb" }}
{{- else if eq $provider "azure" }}
  {{- "azure-application-gateway" }}
{{- else if eq $provider "openshift" }}
  {{- "openshift-default" }}
{{- end }}
{{- end }}

{{- define "neuraltrust-platform.ingress.annotations" -}}
{{- $merged := dict }}
{{- $globalIngress := default dict (default dict .global).ingress }}
{{- $global := default dict .global }}
{{- $platform := include "neuraltrust-platform.platform" (dict "global" $global "ctx" .ctx) }}
{{- $provider := $globalIngress.provider | default "" }}
{{- if not $provider }}
  {{- if eq $platform "aws" }}{{ $provider = "aws" }}
  {{- else if eq $platform "gcp" }}{{ $provider = "gcp" }}
  {{- else if eq $platform "azure" }}{{ $provider = "azure" }}
  {{- else if eq $platform "openshift" }}{{ $provider = "openshift" }}
  {{- else }}{{ $provider = "none" }}
  {{- end }}
{{- end }}
{{- if eq $provider "aws" }}
  {{- $aws := default dict $globalIngress.aws }}
  {{- $_ := set $merged "alb.ingress.kubernetes.io/scheme" ($aws.scheme | default "internet-facing") }}
  {{- $_ := set $merged "alb.ingress.kubernetes.io/target-type" ($aws.targetType | default "ip") }}
  {{- if $aws.groupName }}
    {{- $_ := set $merged "alb.ingress.kubernetes.io/group.name" $aws.groupName }}
  {{- end }}
  {{- if $aws.certificateArn }}
    {{- $_ := set $merged "alb.ingress.kubernetes.io/certificate-arn" $aws.certificateArn }}
    {{- $_ := set $merged "alb.ingress.kubernetes.io/listen-ports" `[{"HTTPS":443}]` }}
    {{- if $aws.sslRedirect }}
      {{- $_ := set $merged "alb.ingress.kubernetes.io/ssl-redirect" ($aws.sslRedirect | toString) }}
    {{- end }}
  {{- end }}
  {{- if $aws.wafAclArn }}
    {{- $_ := set $merged "alb.ingress.kubernetes.io/wafv2-acl-arn" $aws.wafAclArn }}
  {{- end }}
  {{- range $k, $v := (default dict $aws.additionalAnnotations) }}
    {{- $_ := set $merged $k ($v | toString) }}
  {{- end }}
{{- end }}
{{- if eq $provider "gcp" }}
  {{- $gcp := default dict $globalIngress.gcp }}
  {{- $_ := set $merged "kubernetes.io/ingress.class" "gce" }}
  {{- if $gcp.staticIpName }}
    {{- $_ := set $merged "kubernetes.io/ingress.global-static-ip-name" $gcp.staticIpName }}
  {{- end }}
  {{- if $gcp.managedCertificates }}
    {{- $_ := set $merged "networking.gke.io/managed-certificates" $gcp.managedCertificates }}
  {{- end }}
  {{- if $gcp.sslRedirect }}
    {{- $_ := set $merged "networking.gke.io/v1beta1.FrontendConfig" "ssl-redirect" }}
  {{- end }}
  {{- range $k, $v := (default dict $gcp.additionalAnnotations) }}
    {{- $_ := set $merged $k ($v | toString) }}
  {{- end }}
{{- end }}
{{- if eq $provider "azure" }}
  {{- $azure := default dict $globalIngress.azure }}
  {{- if $azure.appGatewayName }}
    {{- $_ := set $merged "appgw.ingress.kubernetes.io/appgw-name" $azure.appGatewayName }}
  {{- end }}
  {{- if $azure.sslCertificate }}
    {{- $_ := set $merged "appgw.ingress.kubernetes.io/appgw-ssl-certificate" $azure.sslCertificate }}
    {{- $_ := set $merged "appgw.ingress.kubernetes.io/appgw-ssl-profile" $azure.sslCertificate }}
  {{- end }}
  {{- if $azure.sslRedirect }}
    {{- $_ := set $merged "appgw.ingress.kubernetes.io/ssl-redirect" "true" }}
  {{- end }}
  {{- if $azure.wafPolicyId }}
    {{- $_ := set $merged "appgw.ingress.kubernetes.io/waf-policy-for-path" $azure.wafPolicyId }}
  {{- end }}
  {{- if $azure.requestTimeout }}
    {{- $_ := set $merged "appgw.ingress.kubernetes.io/request-timeout" ($azure.requestTimeout | toString) }}
  {{- end }}
  {{- range $k, $v := (default dict $azure.additionalAnnotations) }}
    {{- $_ := set $merged $k ($v | toString) }}
  {{- end }}
{{- end }}
{{- if eq $provider "openshift" }}
  {{- $_ := set $merged "route.openshift.io/termination" "edge" }}
  {{- $_ := set $merged "route.openshift.io/insecure-edge-termination-policy" "Redirect" }}
{{- end }}
{{- range $k, $v := (default dict $globalIngress.annotations) }}
  {{- $_ := set $merged $k ($v | toString) }}
{{- end }}
{{- range $k, $v := (default dict .local) }}
  {{- $_ := set $merged $k ($v | toString) }}
{{- end }}
{{- if $merged }}
{{- toYaml $merged }}
{{- end }}
{{- end }}

{{- define "neuraltrust-platform.ingress.defaultTLSSecretName" -}}
{{- $globalIngress := default dict (default dict .global).ingress }}
{{- $tls := default dict $globalIngress.tls }}
{{- if eq (include "neuraltrust-platform.ingress.tlsGenerated" (dict "ctx" .ctx "global" .global)) "true" }}
{{- include "neuraltrust-platform.secretsGenerator.tlsName" (dict "id" "ingress") -}}
{{- else if $tls.secretName }}
{{- $tls.secretName -}}
{{- else -}}
neuraltrust-ingress-tls
{{- end }}
{{- end }}

{{- define "neuraltrust-platform.ingress.autoGenerateTLSSecret" -}}
{{- $globalIngress := default dict (default dict .global).ingress }}
{{- $tls := default dict $globalIngress.tls }}
{{- $enabled := true }}
{{- if hasKey $tls "autoGenerate" }}
  {{- $enabled = $tls.autoGenerate }}
{{- end }}
{{- if $enabled }}true{{- end }}
{{- end }}

{{- define "neuraltrust-platform.ingress.effectiveTLSSecretName" -}}
{{- $localSecretName := .localSecretName | default "" }}
{{- if $localSecretName }}
{{- $localSecretName -}}
{{- else -}}
{{- include "neuraltrust-platform.ingress.defaultTLSSecretName" (dict "ctx" .ctx "global" .global) -}}
{{- end }}
{{- end }}

{{/*
Resolved outbound-email settings, as a YAML dict for `fromYaml`.

The control-plane app builds exactly one transport, chosen by provider
(resend | ses | smtp). Credentials always arrive through a Secret: either the
operator's own via global.email.existingSecret.name, or chart-managed
control-plane-secrets. Legacy controlPlane.secrets.resend* values stay as
fallbacks so existing Resend installs need no changes.

Args: the root context.
*/}}
{{- define "neuraltrust-platform.email.config" -}}
{{- $email := default dict (default dict .Values.global).email }}
{{- $existing := default dict $email.existingSecret }}
{{- $smtp := default dict $email.smtp }}
{{- $ses := default dict $email.ses }}
provider: {{ $email.provider | default "resend" | quote }}
secretName: {{ $existing.name | default "control-plane-secrets" | quote }}
{{- /* With an operator-supplied Secret the chart cannot guarantee a key exists,
       so credential refs are optional: a missing SES key then falls through to
       the pod IAM role rather than blocking startup. */}}
secretOptional: {{ if $existing.name }}true{{ else }}false{{ end }}
resendApiKeyKey: {{ $existing.resendApiKeyKey | default "RESEND_API_KEY" | quote }}
smtpPasswordKey: {{ $existing.smtpPasswordKey | default "SMTP_PASSWORD" | quote }}
sesAccessKeyIdKey: {{ $existing.sesAccessKeyIdKey | default "SES_ACCESS_KEY_ID" | quote }}
sesSecretAccessKeyKey: {{ $existing.sesSecretAccessKeyKey | default "SES_SECRET_ACCESS_KEY" | quote }}
sesRegion: {{ $ses.region | default "" | quote }}
{{- /* Booleans stay unquoted so `fromYaml` yields real bools for `if` checks.
       smtpSecure is quoted at the call site when emitted as an env value. */}}
sesStaticCredentials: {{ if or $ses.accessKeyId $existing.name }}true{{ else }}false{{ end }}
smtpHost: {{ $smtp.host | default "" | quote }}
smtpPort: {{ $smtp.port | default 587 | quote }}
smtpSecure: {{ if kindIs "invalid" $smtp.secure }}true{{ else }}{{ $smtp.secure }}{{ end }}
smtpUser: {{ $smtp.user | default "" | quote }}
{{- /* A user means an authenticated relay, so the password ref is emitted
       whether the password is inline or in the operator's Secret. */}}
smtpAuth: {{ if and $smtp.user (or $smtp.password $existing.name) }}true{{ else }}false{{ end }}
{{- end }}

{{/*
Renders the spec.tls body of an OpenShift Route.

A Route is readable by anyone holding `route/get`, so private key material must
never be copied into it. When `tls.secretName` is set the Route references the
Secret through `spec.tls.externalCertificate` (OpenShift 4.17+, GA) instead of
inlining the PEM. Inline `certificate` / `key` are emitted only when the
operator supplies them explicitly in values.

Args: dict "tls" <ingress tls config map>
*/}}
{{- define "neuraltrust-platform.route.tls" -}}
{{- $tls := default dict .tls }}
termination: {{ $tls.termination | default "edge" }}
{{- if $tls.secretName }}
externalCertificate:
  name: {{ $tls.secretName | quote }}
{{- end }}
{{- if $tls.certificate }}
certificate: {{ $tls.certificate | quote }}
{{- end }}
{{- if $tls.key }}
key: {{ $tls.key | quote }}
{{- end }}
{{- if $tls.caCertificate }}
caCertificate: {{ $tls.caCertificate | quote }}
{{- end }}
{{- if $tls.destinationCACertificate }}
destinationCACertificate: {{ $tls.destinationCACertificate | quote }}
{{- end }}
insecureEdgeTerminationPolicy: {{ $tls.insecureEdgeTerminationPolicy | default "Redirect" }}
{{- end }}

{{/*
Whether an Ingress renders its tls block. Empty when TLS is off, when a
cloud-managed certificate (ACM, GCP managed certificates, Azure) terminates it,
or on the OpenShift router with no certificate supplied: the router turns the
Ingress into an edge Route that serves its own trusted default certificate, and
a tls block naming the chart's self-signed placeholder would replace it.
Args: dict "global" .Values.global "ctx" $ "tlsEnabled" bool
      optional "localSecretName" (the component's own tls.secretName) and
      "explicit" (true when the operator set tls.enabled themselves).
*/}}
{{- define "neuraltrust-platform.ingress.renderTLS" -}}
{{- $globalIngress := default dict (default dict .global).ingress }}
{{- $global := default dict .global }}
{{- $platform := include "neuraltrust-platform.platform" (dict "global" $global "ctx" .ctx) }}
{{- $provider := $globalIngress.provider | default "" }}
{{- if not $provider }}
  {{- if eq $platform "aws" }}{{ $provider = "aws" }}
  {{- else if eq $platform "gcp" }}{{ $provider = "gcp" }}
  {{- else if eq $platform "azure" }}{{ $provider = "azure" }}
  {{- else if eq $platform "openshift" }}{{ $provider = "openshift" }}
  {{- else }}{{ $provider = "none" }}
  {{- end }}
{{- end }}
{{- $routerTLS := false }}
{{- if eq $provider "openshift" }}
  {{- $supplied := or .localSecretName .explicit (not (include "neuraltrust-platform.ingress.autoGenerateTLSSecret" (dict "global" $global))) }}
  {{- if not $supplied }}{{ $routerTLS = true }}{{- end }}
{{- end }}
{{- $cloudTLS := false }}
{{- if eq $provider "aws" }}
  {{- $aws := default dict $globalIngress.aws }}
  {{- if $aws.certificateArn }}{{ $cloudTLS = true }}{{- end }}
{{- else if eq $provider "gcp" }}
  {{- $gcp := default dict $globalIngress.gcp }}
  {{- if $gcp.managedCertificates }}{{ $cloudTLS = true }}{{- end }}
{{- else if eq $provider "azure" }}
  {{- $azure := default dict $globalIngress.azure }}
  {{- if $azure.sslCertificate }}{{ $cloudTLS = true }}{{- end }}
{{- end }}
{{- if and .tlsEnabled (not $cloudTLS) (not $routerTLS) }}true{{- end }}
{{- end }}

{{/*
TLS block for a product subchart Ingress (agentgateway, trustguard, datacore).
An explicit ingress.tls.enabled wins. Unset adds the block only when
the operator supplied the certificate: a local ingress.tls.secretName, or the
shared global.ingress.tls secret with autoGenerate off. A host that serves plain
HTTP today is therefore never moved onto the chart's self-signed placeholder,
which would redirect its callers to a certificate they cannot verify. Same rule
in every mode. Cloud-managed certificates still drop the block.
Call with the subchart context.
*/}}
{{- define "neuraltrust-platform.ingress.productTLS" -}}
{{- $tls := default dict .Values.ingress.tls }}
{{- $enabled := or $tls.secretName (not (include "neuraltrust-platform.ingress.autoGenerateTLSSecret" (dict "global" .Values.global))) }}
{{- $explicit := not (kindIs "invalid" $tls.enabled) }}
{{- if $explicit }}{{ $enabled = $tls.enabled }}{{- end }}
{{- include "neuraltrust-platform.ingress.renderTLS" (dict "global" .Values.global "ctx" . "tlsEnabled" $enabled "localSecretName" ($tls.secretName | default "") "explicit" $explicit) }}
{{- end }}

{{/*
True when global.ingress.provider is gateway-api: every component that would
render an Ingress renders an HTTPRoute instead, attached to the Gateway(s) in
global.ingress.gatewayApi.parentRefs. The chart never creates the Gateway, and
TLS is the Gateway listener's concern.
Args: dict "global" .Values.global
*/}}
{{- define "neuraltrust-platform.ingress.gatewayApi" -}}
{{- $globalIngress := default dict (default dict .global).ingress }}
{{- if eq ($globalIngress.provider | default "") "gateway-api" }}true{{- end }}
{{- end }}

{{/*
HTTPRoute mirroring one Ingress: same hosts, `/` prefix, same backend Service.
An empty host list leaves hostnames unset, which matches every hostname the
parent listener accepts — the same catch-all an Ingress rule without a host is.

On GKE the Gateway health-checks `/` on the serving port unless a
HealthCheckPolicy says otherwise, and most backends answer `/` with a 404, so
when that CRD is served a policy pointing at the readiness path is rendered too.

Args: dict
  "ctx"        chart context (.Values.global, .Capabilities)
  "name"       metadata.name
  "labels"     rendered label block, optional
  "hosts"      list of hostnames (wildcards allowed)
  "service"    backend Service name
  "port"       backend Service port number
  "healthPath" readiness path for the GKE HealthCheckPolicy
  "healthPort" pod port, only when health is served off the traffic port
*/}}
{{- define "neuraltrust-platform.httpRoute" -}}
{{- $gw := default dict (default dict (default dict .ctx.Values.global).ingress).gatewayApi }}
{{- $parentRefs := default list $gw.parentRefs }}
{{- if not $parentRefs }}
{{- fail "global.ingress.provider=gateway-api needs global.ingress.gatewayApi.parentRefs: the existing Gateway the routes attach to, e.g. [{name: internal, namespace: gateway-system}]" }}
{{- end }}
{{- $hosts := list }}
{{- range (default list .hosts) }}
  {{- $h := . | toString | trim }}
  {{- if and $h (not (has $h $hosts)) }}{{ $hosts = append $hosts $h }}{{- end }}
{{- end }}
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: {{ .name }}
  {{- with .labels }}
  labels:
    {{- . | nindent 4 }}
  {{- end }}
spec:
  parentRefs:
    {{- toYaml $parentRefs | nindent 4 }}
  {{- with $hosts }}
  hostnames:
    {{- range . }}
    - {{ . | quote }}
    {{- end }}
  {{- end }}
  rules:
    - matches:
        - path:
            type: PathPrefix
            value: /
      backendRefs:
        - name: {{ .service }}
          port: {{ .port }}
      {{- with $gw.timeouts }}
      timeouts:
        {{- toYaml . | nindent 8 }}
      {{- end }}
{{- if and .healthPath (.ctx.Capabilities.APIVersions.Has "networking.gke.io/v1/HealthCheckPolicy") }}
---
apiVersion: networking.gke.io/v1
kind: HealthCheckPolicy
metadata:
  name: {{ printf "%s-healthcheck" .service | trunc 63 | trimSuffix "-" }}
  {{- with .labels }}
  labels:
    {{- . | nindent 4 }}
  {{- end }}
spec:
  default:
    config:
      type: HTTP
      httpHealthCheck:
        requestPath: {{ .healthPath }}
        {{- with .healthPort }}
        portSpecification: USE_FIXED_PORT
        port: {{ . }}
        {{- end }}
  targetRef:
    group: ""
    kind: Service
    name: {{ .service }}
{{- end }}
{{- end }}

{{- define "neuraltrust-platform.service.negAnnotations" -}}
{{- $global := default dict .global }}
{{- $globalIngress := default dict $global.ingress }}
{{- $platform := include "neuraltrust-platform.platform" (dict "global" $global "ctx" .ctx) }}
{{- $provider := $globalIngress.provider | default "" }}
{{- if not $provider }}
  {{- if eq $platform "gcp" }}{{ $provider = "gcp" }}{{- end }}
{{- end }}
{{- $pscNegName := "" }}
{{- if and (eq $platform "gcp") .pscServiceKey }}
  {{- $negNames := default dict (default dict $global.psc).negNames }}
  {{- if hasKey $negNames .pscServiceKey }}
    {{- $pscNegName = index $negNames .pscServiceKey }}
  {{- end }}
{{- end }}
{{- if $pscNegName }}
cloud.google.com/neg: '{"exposed_ports":{"80":{"name":"{{ $pscNegName }}"}}}'
{{- else if eq $provider "gcp" }}
  {{- $gcp := default dict $globalIngress.gcp }}
  {{- $neg := default dict $gcp.neg }}
  {{- $negEnabled := true }}
  {{- if hasKey $neg "enabled" }}
    {{- $negEnabled = $neg.enabled }}
  {{- end }}
  {{- if $negEnabled }}
cloud.google.com/neg: '{"ingress": true}'
  {{- end }}
{{- end }}
{{- if eq $provider "gcp" }}
  {{- $backendConfigName := include "neuraltrust-platform.service.gkeBackendConfigName" (dict "global" $global "ctx" .ctx "localName" (.backendConfigName | default "")) }}
  {{- if $backendConfigName }}
cloud.google.com/backend-config: {{ printf "{\"default\":\"%s\"}" $backendConfigName | squote }}
  {{- end }}
{{- end }}
{{- end }}

{{- define "neuraltrust-platform.service.gkeBackendConfigName" -}}
{{- $global := default dict .global }}
{{- $globalIngress := default dict $global.ingress }}
{{- $platform := include "neuraltrust-platform.platform" (dict "global" $global "ctx" .ctx) }}
{{- $provider := $globalIngress.provider | default "" }}
{{- if not $provider }}
  {{- if eq $platform "gcp" }}{{ $provider = "gcp" }}{{- end }}
{{- end }}
{{- if eq $provider "gcp" }}
  {{- $gcp := default dict $globalIngress.gcp }}
  {{- if $gcp.backendConfig }}
    {{- $gcp.backendConfig -}}
  {{- else if .localName }}
    {{- .localName -}}
  {{- end }}
{{- end }}
{{- end }}

{{/*
Effective NO_PROXY when global.proxy.enabled.

global.proxy.noProxy is additive: the operator's entries come first, then the
in-cluster base, then every fixed Service name this chart creates. In-cluster
URLs use short Service names (http://datacore, http://control-plane-api-service:80),
which `.svc`, `.cluster.local` and CIDR entries do not match — NO_PROXY is
compared against the hostname before DNS — so they are listed explicitly.
$(KUBERNETES_SERVICE_HOST) is a dependent env var the kubelet expands; it keeps
clients that dial the API server by ClusterIP (client-go) off the proxy.

Every name below is hardcoded or pinned by fullnameOverride. Names the
operator can change are resolved through their helpers (they read only
.Values.global, so they work from any subchart). Firewall worker Services are
`<key>-worker`. The default workers are listed here. The firewall subchart
also adds enabled optional workers, including the decision model.
*/}}
{{- define "neuraltrust-platform.proxy.noProxy" -}}
{{- $p := default dict (default dict .Values.global).proxy -}}
{{- $entries := list -}}
{{- range (splitList "," (toString (default "" $p.noProxy))) -}}
{{- $e := trim . -}}
{{- if $e }}{{- $entries = append $entries $e -}}{{- end -}}
{{- end -}}
{{- $entries = concat $entries (list "localhost" "127.0.0.1" "::1" ".cluster.local" ".svc" "$(KUBERNETES_SERVICE_HOST)") -}}
{{- /* Cloud metadata / workload-identity endpoints are link-local: a proxy can
       never reach them, and the GCP, AWS and Azure SDKs fetch tokens there. */ -}}
{{- $entries = concat $entries (list "169.254.169.254" "metadata.google.internal" "169.254.170.23" "fd00:ec2::254" "fd00:ec2::23") -}}
{{- $entries = concat $entries (list
  "control-plane-api-service" "control-plane-app-service" "data-plane-api-service"
  "control-plane-postgresql" "redis" "clickhouse"
  "datacore" "databridge-northbound" "alertengine-api"
  "agentgateway-admin" "agentgateway-proxy" "agentgateway-mcp"
  "trustguard-control-plane" "trustguard-data-plane"
  "dataagent" "dataagent-trustguard"
  "clickstack-collector" "firewall" "neuraltrust-watchdog"
  "toxicity-worker" "indirect-prompt-injections-worker" "prompt-jailbreak-worker"
  "complexity-worker" "topic-guard-worker" "dlp-worker" "multiturn-guard-worker") -}}
{{- $entries = append $entries (include "neuraltrust-platform.otelCollector.fullname" .) -}}
{{- $entries = append $entries (include "neuraltrust-platform.clickstackEgress.fullname" .) -}}
{{- $fw := .Values.firewall -}}
{{- if and (kindIs "map" $fw) (kindIs "map" $fw.workers) -}}
{{- range $name, $worker := $fw.workers -}}
{{- if $worker.enabled -}}
{{- $entries = append $entries (printf "%s-worker" $name) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- join "," (uniq $entries) -}}
{{- end }}

{{/*
HTTP proxy environment variables, rendered only when global.proxy.enabled.
NODE_USE_ENV_PROXY makes Node's fetch and http(s) agents honour HTTP(S)_PROXY
(they ignore them otherwise); Go and Python ignore it. It ships together with
the additive NO_PROXY above so Node never sends in-cluster calls to the proxy.
*/}}
{{- define "neuraltrust-platform.proxy-env" -}}
{{- /* Takes the root context, or (dict "ctx" . "skip" <extraEnv list>): a name
       the operator already sets in the container's extraEnv is skipped, since a
       duplicate `name:` in one env list fails `helm upgrade`. */ -}}
{{- $ctx := . -}}
{{- $skip := list -}}
{{- if and (kindIs "map" .) (hasKey . "ctx") -}}
{{- $ctx = .ctx -}}
{{- range (default list .skip) }}{{- if .name }}{{- $skip = append $skip .name }}{{- end }}{{- end -}}
{{- end -}}
{{- $p := default dict (default dict $ctx.Values.global).proxy -}}
{{- if $p.enabled }}
{{- $noProxy := include "neuraltrust-platform.proxy.noProxy" $ctx }}
{{- $env := list
  (list "HTTP_PROXY" $p.httpProxy) (list "HTTPS_PROXY" $p.httpsProxy) (list "NO_PROXY" $noProxy)
  (list "http_proxy" $p.httpProxy) (list "https_proxy" $p.httpsProxy) (list "no_proxy" $noProxy)
  (list "NODE_USE_ENV_PROXY" "1") }}
{{- range $env }}
{{- if not (has (index . 0) $skip) }}
- name: {{ index . 0 }}
  value: {{ index . 1 | default "" | toString | quote }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Effective config-sync enablement.
  explicit bool → use it
  null / omitted → true in hybrid, false in external
Usage (subchart): {{ include "neuraltrust-platform.configSync.enabled" . }}
Usage (umbrella): {{ include "neuraltrust-platform.configSync.enabledFrom" (dict "mode" $mode "configSync" $cs) }}
*/}}
{{- define "neuraltrust-platform.configSync.enabled" -}}
{{- $cs := default dict .Values.configSync -}}
{{- $isHybrid := eq (include "neuraltrust-platform.isHybrid" .) "true" -}}
{{- if hasKey $cs "enabled" -}}
  {{- if kindIs "bool" $cs.enabled -}}
    {{- if $cs.enabled }}true{{- end -}}
  {{- else if $isHybrid -}}
true
  {{- end -}}
{{- else if $isHybrid -}}
true
{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.configSync.enabledFrom" -}}
{{- $cs := default dict .configSync -}}
{{- $isHybrid := has (.mode | default "hybrid") (list "hybrid" "dedicated") -}}
{{- if hasKey $cs "enabled" -}}
  {{- if kindIs "bool" $cs.enabled -}}
    {{- if $cs.enabled }}true{{- end -}}
  {{- else if $isHybrid -}}
true
  {{- end -}}
{{- else if $isHybrid -}}
true
{{- end -}}
{{- end }}

{{/*
Public config-sync hostname for a product, without port.

The single source of truth for both ends of the same wire: a hybrid data plane
builds its CONFIG_SYNC_GRPC_ENDPOINT from this (below), and a saas control plane
puts it in the listener certificate's SANs and publishes a Service for it. Both
sides resolve global.controlPlane.domain the same way, so retargeting a customer
domain moves client and server together.

Usage: {{ include "neuraltrust-platform.configSync.publicHost" (dict "ctx" . "product" "trustguard") }}
*/}}
{{- define "neuraltrust-platform.configSync.publicHost" -}}
{{- $ctx := .ctx -}}
{{- $cs := default dict $ctx.Values.configSync -}}
{{- $domain := $cs.saasDomain | default (include "neuraltrust-platform.saas.domain" $ctx) -}}
{{- printf "%s-configsync.%s" .product $domain -}}
{{- end }}

{{/*
Read a value that should be a boolean but may arrive as a string.

Flux `valuesFrom`, Helmfile and `--set-string` all deliver "false" rather than
false, and a Go template treats any non-empty string as true. For a flag that
puts a listener on a public load balancer or decides whether a certificate is
trusted, guessing wrong in that direction is the unsafe one. Absent, nil and ""
fall back to the supplied default; "false", "0", "no" and "off" are false.

Emits "true" or nothing, so callers compare against "true".

Usage: {{ include "neuraltrust-platform.boolish" (dict "value" $v "default" false) }}
*/}}
{{- define "neuraltrust-platform.boolish" -}}
{{- $s := "" -}}
{{- if not (kindIs "invalid" .value) -}}
{{- $s = .value | toString | trim | lower -}}
{{- end -}}
{{- if not $s -}}
{{- if .default }}true{{- end -}}
{{- else if not (has $s (list "false" "0" "no" "off")) -}}
true
{{- end -}}
{{- end }}

{{/*
global.storageClass, for a volume created now by a component that did not
always read it (ClickHouse, PostgreSQL, the watchdog). Empty with
global.inheritStorageClass: false, which keeps their volumes on the cluster's
default class.

A volume's class is immutable, so callers use this only for a volume that does
not exist yet; an existing one keeps the class it has.

Usage: {{ include "neuraltrust-platform.inheritedStorageClass" . }}
*/}}
{{- define "neuraltrust-platform.inheritedStorageClass" -}}
{{- $g := default dict .Values.global -}}
{{- if include "neuraltrust-platform.boolish" (dict "value" $g.inheritStorageClass "default" true) -}}
{{- $g.storageClass | default "" | toString | trim -}}
{{- end -}}
{{- end }}

{{/*
The class for the first volumeClaimTemplate of a StatefulSet, or nothing to
leave the field out. In order:
  1. `own`, the component's own persistence.storageClass
  2. what the live StatefulSet has, including no class at all: the template is
     immutable, so anything else fails the upgrade
  3. inheritedStorageClass, when there is no live volume template
`helm template` and Argo CD cannot look the StatefulSet up, so they go from 1
to 3; global.inheritStorageClass: false is the way out there.

Usage: {{ include "neuraltrust-platform.statefulSetStorageClass" (dict "ctx" . "name" $fullname "own" .Values.persistence.storageClass) }}
*/}}
{{- define "neuraltrust-platform.statefulSetStorageClass" -}}
{{- if .own -}}
{{- .own -}}
{{- else -}}
{{- $live := lookup "apps/v1" "StatefulSet" .ctx.Release.Namespace .name -}}
{{- $templates := dig "spec" "volumeClaimTemplates" list (default dict $live) -}}
{{- if $templates -}}
{{- dig "spec" "storageClassName" "" (first $templates) -}}
{{- else -}}
{{- include "neuraltrust-platform.inheritedStorageClass" .ctx -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
Annotation on the PostgreSQL PVC whose class came from global.storageClass. The
API server fills in the class of a PVC created without one, so the live object
alone does not say whether the chart rendered it. It has to know: adding the
field to a PVC that never had it makes a later `helm rollback` fail, and so does
dropping it from one that did.
*/}}
{{- define "neuraltrust-platform.inheritedStorageClass.marker" -}}neuraltrust.ai/inherited-storage-class{{- end }}

{{/*
An optional feature flag, normalised to "on", "off" or "auto".

Distinct from `boolish` because unset is a third state rather than a default:
these features decide for themselves whether they can work, and "the operator
said nothing" has to stay tellable apart from "the operator said no".

`enabled` is read in two places — the feature's own helper family and
validate-values — and a raw `kindIs "bool"` test disagrees with Go truthiness for
a string. That is not exotic: a Flux HelmRelease sourcing values from a ConfigMap
yields every value as a string, as does Helmfile templating, so `enabled: "false"`
would otherwise turn a feature ON in external and get a hybrid install rejected
for disabling it.

Anything that is neither truthy nor falsy fails loudly rather than being guessed
at. `path` names the value in the message and `hint` names the feature.

Usage: {{ include "neuraltrust-platform.tristate" (dict "raw" $raw "path" "global.mcpOAuth.enabled" "hint" "MCP OAuth") }}
*/}}
{{- define "neuraltrust-platform.tristate" -}}
{{- $raw := .raw -}}
{{- if kindIs "invalid" $raw -}}
auto
{{- else if kindIs "bool" $raw -}}
{{- if $raw }}on{{ else }}off{{ end -}}
{{- else -}}
{{- $v := toString $raw | trim | lower -}}
{{- if eq $v "" -}}
auto
{{- else if has $v (list "true" "yes" "on" "1") -}}
on
{{- else if has $v (list "false" "no" "off" "0") -}}
off
{{- else -}}
{{- fail (printf "%s must be true, false, or unset for automatic (got %q). Leave it unset to have %s follow the deployment mode." .path $raw .hint) -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
Whether a product's config-sync gRPC listener gets published outside the cluster.

Only saas has a reason to: hybrid dials someone else's control plane, and
external keeps its data planes in the same cluster, so ClusterIP is enough there
and stays that way. Opt out per product with configSync.expose.enabled=false when
a remote cluster reaches the listener over a private link instead.

Usage: {{ include "neuraltrust-platform.configSync.expose" (dict "ctx" .) }}
*/}}
{{- define "neuraltrust-platform.configSync.expose" -}}
{{- $ctx := .ctx -}}
{{- if eq (include "neuraltrust-platform.isSaas" $ctx) "true" -}}
{{- $expose := default dict (default dict $ctx.Values.configSync).expose -}}
{{- include "neuraltrust-platform.boolish" (dict "value" $expose.enabled "default" true) -}}
{{- end -}}
{{- end }}

{{/*
Whether a published config-sync listener may present the self-signed certificate
the chart generates for it.

Happy path (saas, no BYO secret): default true — chart mints the leaf and the
operator distributes the CA via scripts/export-controlplane-ca.sh. Bring your
own with grpcTls.existingSecret (selfSignedTls is then ignored). Explicit
selfSignedTls: false without a secret still fails at the public Service render.

Usage: {{ include "neuraltrust-platform.configSync.publicSelfSigned" (dict "ctx" .) }}
*/}}
{{- define "neuraltrust-platform.configSync.publicSelfSigned" -}}
{{- $ctx := .ctx -}}
{{- if eq (include "neuraltrust-platform.configSync.expose" (dict "ctx" $ctx)) "true" -}}
{{- $cs := default dict $ctx.Values.configSync -}}
{{- $expose := default dict $cs.expose -}}
{{- $grpcTls := default dict $cs.grpcTls -}}
{{- if $grpcTls.existingSecret | default "" -}}
false
{{- else -}}
{{- include "neuraltrust-platform.boolish" (dict "value" $expose.selfSignedTls "default" true) -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
L4 load-balancer scheme for saas southbound listeners (DataBridge, config-sync).
global.controlPlane.loadBalancerScheme: "internal" (default) | "internet-facing".
*/}}
{{- define "neuraltrust-platform.controlPlane.loadBalancerScheme" -}}
{{- $cp := default dict (default dict .Values.global).controlPlane -}}
{{- $scheme := $cp.loadBalancerScheme | default "internal" | toString | trim | lower -}}
{{- if not (has $scheme (list "internal" "internet-facing")) -}}
{{- fail (printf "global.controlPlane.loadBalancerScheme must be \"internal\" or \"internet-facing\" (got %q)" $scheme) -}}
{{- end -}}
{{- $scheme -}}
{{- end }}

{{/*
Annotations for saas L4 Services: cloud defaults first, local keys layered on
top. global.controlPlane.loadBalancerScheme decides on every cloud whether the
address is private, so a central control plane is never published by accident:

  aws    internal NLB (aws-load-balancer-scheme), or internet-facing
  azure  azure-load-balancer-internal "true", or "false" for internet-facing
  gcp    networking.gke.io/load-balancer-type Internal; internet-facing adds
         nothing, an external load balancer being GKE's default
  other  a plain LoadBalancer: the scheme has no portable annotation, so set
         the platform's own through the Service's local annotations

Local annotations MERGE rather than replace. Replacing meant a local block that
set any key at all silently dropped the scheme derived from
global.controlPlane.loadBalancerScheme — the Service came up internal, a remote
data plane in another VPC dialled an RFC1918 address, and the resulting
`i/o timeout` looked like an application fault rather than a values one. Same
shape as neuraltrust-platform.ingress.annotations. An explicit local
annotation (an aws-load-balancer-scheme, say) still wins.

Usage: {{ include "neuraltrust-platform.controlPlane.l4Annotations" (dict "ctx" . "local" $annotations) }}
*/}}
{{- define "neuraltrust-platform.controlPlane.l4Annotations" -}}
{{- $ctx := .ctx -}}
{{- $local := default dict .local -}}
{{- $merged := dict -}}
{{- $platform := include "neuraltrust-platform.platform" (dict "global" $ctx.Values.global "ctx" $ctx) | lower -}}
{{- $scheme := include "neuraltrust-platform.controlPlane.loadBalancerScheme" $ctx -}}
{{- if eq $platform "aws" -}}
{{- $_ := set $merged "service.beta.kubernetes.io/aws-load-balancer-type" "nlb" -}}
{{- $_ := set $merged "service.beta.kubernetes.io/aws-load-balancer-scheme" $scheme -}}
{{- $_ := set $merged "service.beta.kubernetes.io/aws-load-balancer-nlb-target-type" "ip" -}}
{{- else if eq $platform "azure" -}}
{{- $_ := set $merged "service.beta.kubernetes.io/azure-load-balancer-internal" (ternary "true" "false" (eq $scheme "internal")) -}}
{{- else if and (eq $platform "gcp") (eq $scheme "internal") -}}
{{- $_ := set $merged "networking.gke.io/load-balancer-type" "Internal" -}}
{{- end -}}
{{- range $k, $v := $local -}}
{{- $_ := set $merged $k ($v | toString) -}}
{{- end -}}
{{- if $merged -}}
{{- toYaml $merged -}}
{{- end -}}
{{- end }}

{{/*
The published config-sync Service, shared by both products so the two cannot
drift. Layer 4 on purpose: the control plane already terminates TLS on its own
listener (configSync.grpcTls), and an Ingress in front would have to re-terminate
it and re-encrypt gRPC with controller-specific annotations that differ on every
cloud. A LoadBalancer passing TCP through behaves the same on EKS, GKE and AKS.

Usage: {{ include "neuraltrust-platform.configSync.publicService" (dict "ctx" . "product" "trustguard" "name" ... "labels" ... "selectorLabels" ... "targetPort" ...) }}
*/}}
{{- define "neuraltrust-platform.configSync.publicService" -}}
{{- $ctx := .ctx -}}
{{- $expose := default dict (default dict $ctx.Values.configSync).expose -}}
{{- $annos := include "neuraltrust-platform.controlPlane.l4Annotations" (dict "ctx" $ctx "local" $expose.annotations) -}}
apiVersion: v1
kind: Service
metadata:
  name: {{ printf "%s-configsync" .name }}
  namespace: {{ $ctx.Release.Namespace }}
  labels:
    {{- .labels | nindent 4 }}
    app.kubernetes.io/component: configsync-public
  annotations:
    neuraltrust.ai/config-sync-host: {{ include "neuraltrust-platform.configSync.publicHost" (dict "ctx" $ctx "product" .product) | quote }}
    {{- with $annos }}
    {{- . | nindent 4 }}
    {{- end }}
spec:
  type: {{ $expose.type | default "LoadBalancer" }}
  {{- with $expose.loadBalancerClass }}
  loadBalancerClass: {{ . | quote }}
  {{- end }}
  {{- with $expose.loadBalancerIP }}
  loadBalancerIP: {{ . | quote }}
  {{- end }}
  {{- with $expose.externalTrafficPolicy }}
  externalTrafficPolicy: {{ . | quote }}
  {{- end }}
  {{- with $expose.loadBalancerSourceRanges }}
  loadBalancerSourceRanges:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  selector:
    {{- .selectorLabels | nindent 4 }}
  ports:
    - name: grpc
      port: {{ $expose.port | default 443 }}
      targetPort: {{ .targetPort }}
      protocol: TCP
{{- end }}

{{/*
Config-sync env. Hybrid: public config-sync host:443. External: in-cluster Service.
Usage: {{- include "neuraltrust-platform.configSyncEnv" (dict "ctx" . "product" "trustguard") | nindent 8 }}
*/}}
{{- define "neuraltrust-platform.configSyncEnv" -}}
{{- $ctx := .ctx -}}
{{- $product := .product -}}
{{- $tlsCaPath := .tlsCaPath | default "" -}}
{{- $cs := default dict $ctx.Values.configSync -}}
{{- if eq (include "neuraltrust-platform.configSync.enabled" $ctx) "true" -}}
{{- $isExternal := eq (include "neuraltrust-platform.isExternal" $ctx) "true" -}}
{{- $endpoint := "" -}}
{{- $serverName := "" -}}
{{- $insecure := false -}}
{{- $caPath := "" -}}
{{- if $isExternal -}}
  {{- if $tlsCaPath -}}
    {{- $caPath = $tlsCaPath -}}
  {{- else -}}
    {{- $insecure = ternary $cs.tlsInsecure true (hasKey $cs "tlsInsecure") -}}
    {{- $caPath = $cs.tlsCa -}}
  {{- end -}}
  {{- $endpoint = $cs.endpoint | default "" | toString | trim -}}
  {{- if not $endpoint -}}
    {{- $endpoint = printf "%s.%s.svc.cluster.local:%v" $ctx.Values.controlPlane.name $ctx.Release.Namespace $ctx.Values.controlPlane.ports.grpc -}}
  {{- end -}}
  {{- $serverName = $cs.serverName | default (regexReplaceAll ":[0-9]+$" $endpoint "") -}}
{{- else -}}
  {{- /* Hybrid / saas-as-client: domain + optional raw NLB dial + shared CA. */ -}}
  {{- $endpoint = include "neuraltrust-platform.controlPlane.configSyncAddr" (dict "ctx" $ctx "product" $product) -}}
  {{- $serverName = include "neuraltrust-platform.controlPlane.configSyncServerName" (dict "ctx" $ctx "product" $product) -}}
  {{- if $tlsCaPath -}}
    {{- $caPath = $tlsCaPath -}}
  {{- else -}}
    {{- $caPath = include "neuraltrust-platform.controlPlane.configSyncTlsCa" $ctx -}}
  {{- end -}}
{{- end -}}
- name: CONFIG_SYNC_DATA_PLANE_ENABLED
  value: "true"
- name: CONFIG_SYNC_GRPC_ENDPOINT
  value: {{ $endpoint | quote }}
{{- if $insecure }}
- name: CONFIG_SYNC_TLS_INSECURE
  value: "true"
{{- else }}
- name: CONFIG_SYNC_TLS_INSECURE
  value: "false"
- name: CONFIG_SYNC_TLS_SERVER_NAME
  value: {{ $serverName | quote }}
{{- with $caPath }}
- name: CONFIG_SYNC_TLS_CA
  value: {{ . | quote }}
{{- end }}
{{- end }}
{{- end -}}
{{- end }}

{{/*
Config-sync credentials from a dedicated operator-owned Secret. Explicit env
wins over the chart-managed service Secret loaded through envFrom.

Only the SaaS-issued token is taken from the operator Secret. The LKG key
encrypts a local snapshot file, so it is generated by the chart and arrives
through the envFrom those workloads already carry.

Whether it is referenced here depends solely on Secret ownership, never on
`lookup`. That is deliberate: a gate that reads the cluster renders one way
under `helm upgrade` and another under `helm template`, ArgoCD, `--dry-run`, or
any CI identity without RBAC to read Secrets — same values, different pod spec,
and the divergence only surfaces in production. So when the chart owns the
service Secret the key always comes from there, and when it owns nothing
(autoGenerateSecrets=false or preserveExistingSecrets) the operator Secret is
the only possible source and the reference is always emitted.

The cost is that a pre-2.6 operator Secret carrying its own LKG key is no longer
read on the default path. That is safe: the key only decrypts a cache on an
emptyDir that is discarded on restart regardless, and a mismatch costs one
refetch. Operators who need a specific value set `configSync.lkgKey`, which is
deterministic and does not depend on how the chart was rendered.
*/}}
{{/*
Whether the in-cluster secrets generator owns this component's config-sync LKG
key: config-sync is on, the generator is active, and the chart owns the service
Secret the key would otherwise live in. Decided from values alone, so the pod
spec is the same under helm upgrade and helm template. Subchart context.
*/}}
{{- define "neuraltrust-platform.configSync.lkgGenerated" -}}
{{- if and
  (eq (include "neuraltrust-platform.configSync.enabled" .) "true")
  (eq (include "neuraltrust-platform.secretsGenerator.active" .) "true")
  (include "neuraltrust-platform.autoGenerateSecrets" .)
  (not .Values.global.preserveExistingSecrets) -}}true{{- end -}}
{{- end }}

{{/*
The key of the generated Secret holding this component's LKG key, e.g.
TRUSTGUARD_CONFIG_SYNC_LKG_KEY. One per component, as each had its own.
*/}}
{{- define "neuraltrust-platform.configSync.lkgGeneratedKey" -}}
{{- printf "%s_CONFIG_SYNC_LKG_KEY" (.Chart.Name | upper | replace "-" "_") -}}
{{- end }}

{{- define "neuraltrust-platform.configSyncTokenEnv" -}}
{{- /* Under the secrets generator the LKG key is read from the generated
       Secret: an explicit env entry, which outranks the copy an older chart
       left in the service Secret loaded with envFrom. */}}
{{- if eq (include "neuraltrust-platform.configSync.lkgGenerated" .) "true" }}
- name: CONFIG_SYNC_LKG_KEY
  valueFrom:
    secretKeyRef:
      name: {{ include "neuraltrust-platform.secretsGenerator.name" . | quote }}
      key: {{ include "neuraltrust-platform.configSync.lkgGeneratedKey" . | quote }}
{{- end }}
{{- $cs := default dict .Values.configSync -}}
{{- $existing := default dict $cs.existingSecret -}}
{{- if and (eq (include "neuraltrust-platform.configSync.enabled" .) "true") $existing.name }}
- name: CONFIG_SYNC_TOKEN
  valueFrom:
    secretKeyRef:
      name: {{ $existing.name | quote }}
      key: {{ $existing.tokenKey | default "CONFIG_SYNC_TOKEN" | quote }}
{{- $chartOwnsServiceSecret := and (include "neuraltrust-platform.autoGenerateSecrets" .) (not .Values.global.preserveExistingSecrets) }}
{{- if not $chartOwnsServiceSecret }}
- name: CONFIG_SYNC_LKG_KEY
  valueFrom:
    secretKeyRef:
      name: {{ $existing.name | quote }}
      key: {{ $existing.lkgKey | default "CONFIG_SYNC_LKG_KEY" | quote }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Config-sync shared token / LKG cache key.
*/}}
{{- define "neuraltrust-platform.configSync.token" -}}
{{- $cs := default dict .ctx.Values.configSync -}}
{{- $existing := .existingSecret -}}
{{- if and $cs.token (ne ($cs.token | toString) "") -}}
{{- $cs.token -}}
{{- else if and $existing (kindIs "map" $existing) (index $existing "data") (hasKey $existing.data "CONFIG_SYNC_TOKEN") -}}
{{- index $existing.data "CONFIG_SYNC_TOKEN" | b64dec -}}
{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.configSync.lkgKey" -}}
{{- $cs := default dict .ctx.Values.configSync -}}
{{- $existing := .existingSecret -}}
{{- if and $cs.lkgKey (ne ($cs.lkgKey | toString) "") -}}
{{- $cs.lkgKey -}}
{{- else if and $existing (kindIs "map" $existing) (index $existing "data") (hasKey $existing.data "CONFIG_SYNC_LKG_KEY") -}}
{{- index $existing.data "CONFIG_SYNC_LKG_KEY" | b64dec -}}
{{- else -}}
{{- randBytes 32 -}}
{{- end -}}
{{- end }}

{{/*
ClickStack defaults + OTLP env helpers.
*/}}
{{- define "neuraltrust-platform.clickstack.defaultEndpoint" -}}
https://telemetry.neuraltrust.ai/v1/logs
{{- end }}
{{- define "neuraltrust-platform.clickstack.defaultProtocol" -}}
http/protobuf
{{- end }}

{{/*
Hybrid product OTLP metadata export is always on (no opt-out). EXTERNAL ignores this.
*/}}
{{- define "neuraltrust-platform.clickstackHybridEnabled" -}}
{{- if and (eq (include "neuraltrust-platform.isHybrid" .) "true") (ne (include "neuraltrust-platform.isDedicated" .) "true") -}}
true
{{- end -}}
{{- end }}

{{/*
Dedicated: the collector's auth header, from the platform Secret
(global.platformSecret.existingSecret). Optional, so a collector that takes no
header needs nothing there.
*/}}
{{- define "neuraltrust-platform.clickstack.dedicatedOtlpHeadersEnv" -}}
- name: OTEL_EXPORTER_OTLP_HEADERS
  valueFrom:
    secretKeyRef:
      name: {{ (default dict (default dict (default dict .Values.global).platformSecret).existingSecret).name | quote }}
      key: OTEL_EXPORTER_OTLP_HEADERS
      optional: true
{{- end }}

{{/*
Dedicated: OTLP straight to the cluster's collector, global.clickstack.endpoint
(OTLP/HTTP base URL), the same way the shared data planes of that cluster export.
*/}}
{{- define "neuraltrust-platform.clickstack.dedicatedOtlpEnv" -}}
{{- $endpoint := (default dict (default dict .Values.global).clickstack).endpoint | default "" | toString | trimSuffix "/" -}}
OTEL_EXPORTER_OTLP_ENDPOINT: {{ printf "%s/v1/logs" $endpoint | quote }}
OTEL_EXPORTER_OTLP_PROTOCOL: {{ include "neuraltrust-platform.clickstack.defaultProtocol" . | quote }}
OTEL_EXPORTER_OTLP_INSECURE: {{ ternary "true" "false" (hasPrefix "http://" $endpoint) | quote }}
{{- end }}

{{/*
Enrolment credential is resolvable for at least one DataAgent instance.
*/}}
{{- define "neuraltrust-platform.clickstack.enrolmentReady" -}}
{{- if eq (include "neuraltrust-platform.dataagentEnabled" .) "true" -}}true{{- end -}}
{{- end }}

{{/*
True when hybrid should co-locate the OTLP egress sidecar on the primary
DataAgent. EXTERNAL installs never enable this.
*/}}
{{- define "neuraltrust-platform.clickstackEgress.enabled" -}}
{{- if and
  (eq (include "neuraltrust-platform.clickstackHybridEnabled" .) "true")
  (eq (include "neuraltrust-platform.dataagentEnabled" .) "true")
-}}true{{- end -}}
{{- end }}

{{/*
True when apps send plain OTLP to the local egress ClusterIP (DataAgent sidecar).
*/}}
{{- define "neuraltrust-platform.clickstackEgress.useLocalEndpoint" -}}
{{- if eq (include "neuraltrust-platform.clickstackHybridEnabled" .) "true" -}}
true
{{- end -}}
{{- end }}

{{/*
Name of the hybrid egress Service (and the prefix of its -config ConfigMap).
global.clickstack.egress.fullnameOverride is the documented key. nameOverride,
which values.yaml documented before and no template read, is accepted as a
fallback so a value already set starts working; fullnameOverride wins.
*/}}
{{- define "neuraltrust-platform.clickstackEgress.fullname" -}}
{{- $cfg := default dict (default dict (default dict .Values.global).clickstack).egress -}}
{{- coalesce $cfg.fullnameOverride $cfg.nameOverride "clickstack-egress-collector" | trunc 63 | trimSuffix "-" -}}
{{- end }}

{{/*
OTel listen endpoint host:port for the egress sidecar (health / OTLP).
Call with (dict "ctx" $ "port" 4317). Default listenHost "::" → "[::]:port"
(dual-stack on Linux). IPv4 literals (e.g. 0.0.0.0) are emitted unbracketed.
*/}}
{{- define "neuraltrust-platform.clickstackEgress.listenEndpoint" -}}
{{- $cfg := default dict (default dict (default dict .ctx.Values.global).clickstack).egress -}}
{{- $host := default "::" $cfg.listenHost -}}
{{- $port := .port -}}
{{- if hasPrefix "[" $host -}}
{{- printf "%s:%v" $host $port -}}
{{- else if contains ":" $host -}}
{{- printf "[%s]:%v" $host $port -}}
{{- else -}}
{{- printf "%s:%v" $host $port -}}
{{- end -}}
{{- end }}

{{/*
"true" when the operator opted in to operational telemetry
(global.observability.operationalTelemetry), else empty. Consent gate for the
services' own traces and metrics: in hybrid they leave the cluster for
NeuralTrust, so nothing renders them on by default.
*/}}
{{- define "neuraltrust-platform.operationalTelemetry.enabled" -}}
{{- $obs := default dict (default dict .Values.global).observability -}}
{{- if eq (toString (default false $obs.operationalTelemetry)) "true" -}}true
{{- else if and (eq (include "neuraltrust-platform.supportTelemetry.enabled" .) "true") (eq (include "neuraltrust-platform.isHybrid" .) "true") (ne (include "neuraltrust-platform.isDedicated" .) "true") -}}true
{{- end -}}
{{- end -}}

{{/*
"true" when the operator opted in to support telemetry
(global.observability.supportTelemetry.enabled), else empty. In hybrid it is
the same consent as operationalTelemetry (see above); in external and saas the
watchdog sends it (supportTelemetry.forwarder); dedicated ignores it.
*/}}
{{- define "neuraltrust-platform.supportTelemetry.enabled" -}}
{{- $obs := default dict (default dict .Values.global).observability -}}
{{- $st := default dict $obs.supportTelemetry -}}
{{- if eq (toString (default false $st.enabled)) "true" -}}true{{- end -}}
{{- end -}}

{{/*
"true" when the watchdog forwards support telemetry: opted in, in external or
saas mode. The watchdog reads the allowlisted metrics from the in-release
ClickHouse and sends them to the NeuralTrust hosts of the region.
*/}}
{{- define "neuraltrust-platform.supportTelemetry.forwarder" -}}
{{- if and (eq (include "neuraltrust-platform.supportTelemetry.enabled" .) "true") (eq (include "neuraltrust-platform.isExternal" .) "true") -}}true{{- end -}}
{{- end -}}

{{/*
Secret and key holding the support telemetry enrolment token: the operator's
enrolment.existingSecret, else the chart's own (rendered from enrolment.token).
*/}}
{{- define "neuraltrust-platform.supportTelemetry.enrolmentSecretName" -}}
{{- $obs := default dict (default dict .Values.global).observability -}}
{{- $enr := default dict (default dict $obs.supportTelemetry).enrolment -}}
{{- default "neuraltrust-watchdog-support-telemetry" $enr.existingSecret -}}
{{- end -}}

{{- define "neuraltrust-platform.supportTelemetry.enrolmentSecretKey" -}}
{{- $obs := default dict (default dict .Values.global).observability -}}
{{- $enr := default dict (default dict $obs.supportTelemetry).enrolment -}}
{{- default "ENROLMENT_TOKEN" $enr.secretKey -}}
{{- end -}}

{{/*
Support telemetry allowlist: the only metric names, datapoint attribute keys
and resource attribute keys an install may send to NeuralTrust, the services
they may come from, and the shape each datapoint attribute value must have.
Every value these keys take comes from a fixed set in the product code; a
value outside its shape leaves as "other". The public docs list the same set;
change both together. Dots are written [.] so the patterns need no escaping in
YAML or OTTL strings.
*/}}
{{- define "neuraltrust-platform.supportTelemetry.metricNamesRegex" -}}
^(http[.]server[.]request[.]duration|agentgateway[.]request[.]outcome_total|trustguard[.]evaluate[.]requests|trustguard[.]evaluate[.]duration|nt[.]service[.]uptime|watchdog[.]up)$
{{- end -}}

{{- /* The services allowlisted metrics may come from. Other services emit
       http.server.request.duration and nt.service.uptime too, with their own
       routes, and are dropped. watchdog.up is the exception: its sender is the
       watchdog (senderServiceName). */ -}}
{{- define "neuraltrust-platform.supportTelemetry.servicesRegex" -}}
^(trustgate|trustguard)$
{{- end -}}

{{- define "neuraltrust-platform.supportTelemetry.senderServiceName" -}}
neuraltrust-watchdog
{{- end -}}

{{- /* Datapoint attribute key -> the shape its value must match. The keys are
       the datapoint attribute allowlist (pointAttributesRegex). */ -}}
{{- define "neuraltrust-platform.supportTelemetry.pointAttributeShapes" -}}
effectiveOutcome: '^(allow|report|skip|transform|ask|block|error|other)$'
engine: '^v[0-9]{1,2}$'
http.request.method: '^(GET|HEAD|POST|PUT|DELETE|CONNECT|OPTIONS|TRACE|PATCH|_OTHER|other)$'
http.response.status_class: '^[1-5]xx$'
http.response.status_code: '^[1-5][0-9]{2}$'
http.route: '^((/[a-z0-9_.{}-]{1,32}){1,6}|[a-z0-9_.]{1,64})$'
operation: '^(evaluate|evaluate_claude|other)$'
outcome: '^(allowed|denied_auth|denied_forbidden|denied_throttled|denied_policy|client_error|server_error|probe|other)$'
plane: '^(proxy|mcp|agent|admin|data|control|other)$'
route: '^[a-z0-9_.]{1,64}$'
status: '^[1-5]xx$'
{{- end -}}

{{- define "neuraltrust-platform.supportTelemetry.pointAttributesRegex" -}}
{{- $keys := list -}}
{{- range $k := keys (include "neuraltrust-platform.supportTelemetry.pointAttributeShapes" . | fromYaml) | sortAlpha -}}
{{- $keys = append $keys (replace "." "[.]" $k) -}}
{{- end -}}
^({{ join "|" $keys }})$
{{- end -}}

{{- define "neuraltrust-platform.supportTelemetry.resourceAttributesRegex" -}}
^(service[.]name|service[.]version|service[.]instance[.]id|nt[.]deployment_mode|nt[.]support_sender)$
{{- end -}}

{{- define "neuraltrust-platform.supportTelemetry.versionRegex" -}}
^[A-Za-z0-9._+-]{1,64}$
{{- end -}}

{{- define "neuraltrust-platform.clickstackEgress.endpointHost" -}}
{{- printf "%s.%s.svc.cluster.local" (include "neuraltrust-platform.clickstackEgress.fullname" .) .Release.Namespace -}}
{{- end }}

{{- define "neuraltrust-platform.clickstackEgress.otlpHTTPEndpoint" -}}
{{- printf "http://%s:4318/v1/logs" (include "neuraltrust-platform.clickstackEgress.endpointHost" .) -}}
{{- end }}

{{/*
Signal-neutral OTLP/HTTP base (:4318, no /v1/logs) for the hybrid egress
collector. Watchdog (and any multi-signal SDK) expands /v1/{logs,traces,metrics}
itself — reusing otlpHTTPEndpoint would double-append and 404.
*/}}
{{- define "neuraltrust-platform.clickstackEgress.otlpHTTPBaseEndpoint" -}}
{{- printf "http://%s:4318" (include "neuraltrust-platform.clickstackEgress.endpointHost" .) -}}
{{- end }}

{{/*
Signal-neutral OTLP/HTTP base for the in-release ClickStack collector (external).
*/}}
{{- define "neuraltrust-platform.clickstack.externalOtlpHTTPBaseEndpoint" -}}
{{- printf "http://clickstack-collector.%s.svc.cluster.local:4318" .Release.Namespace -}}
{{- end }}

{{/*
Loopback OAuth broker on the DataAgent container. Not overridable — trust is
pod-local; public DataCore token URLs are intentionally unsupported.
*/}}
{{- define "neuraltrust-platform.clickstackEgress.tokenURL" -}}
http://127.0.0.1:9465/oauth/token
{{- end }}

{{- define "neuraltrust-platform.clickstackEgress.clientId" -}}
{{- $cfg := default dict (default dict (default dict .Values.global).clickstack).egress -}}
{{- default "otlp-egress" $cfg.clientId -}}
{{- end }}

{{/*
Non-secret placeholder for oauth2client (required by the extension). Real auth
is the DataAgent loopback broker + enrolment on the DataAgent gRPC connection.
*/}}
{{- define "neuraltrust-platform.clickstackEgress.clientSecret" -}}
{{- $cfg := default dict (default dict (default dict .Values.global).clickstack).egress -}}
{{- default "unused" $cfg.clientSecret -}}
{{- end }}

{{/*
OTLP/HTTP base for the egress exporter (no /v1/logs). Defaults to the
global.saasRegion telemetry host; override via global.clickstack.egress.endpoint
or legacy global.clickstack.endpoint (path stripped if present).
*/}}
{{- define "neuraltrust-platform.clickstackEgress.saasEndpoint" -}}
{{- $clickstack := default dict (default dict .Values.global).clickstack -}}
{{- $cfg := default dict $clickstack.egress -}}
{{- $cp := default dict (default dict .Values.global).controlPlane -}}
{{- $raw := $cfg.endpoint | default "" | toString | trim -}}
{{- if not $raw -}}
  {{- $raw = $cp.telemetryUrl | default "" | toString | trim -}}
{{- end -}}
{{- if not $raw -}}
  {{- $raw = $clickstack.endpoint | default "" | toString | trim -}}
{{- end -}}
{{- if not $raw -}}
  {{- $raw = include "neuraltrust-platform.saas.telemetryEndpoint" . -}}
{{- end -}}
{{- trimSuffix "/v1/logs" (trimSuffix "/" $raw) -}}
{{- end }}

{{/*
Secret name the egress collector mounts as its OTLP exporter CA.

Precedence: global.clickstack.egress.tlsCaSecretName → controlPlane.caSecretName
(via controlPlane.caSecretName helper, which also honours customCaCert).
*/}}
{{- define "neuraltrust-platform.clickstackEgress.tlsCaSecretName" -}}
{{- $cfg := default dict (default dict (default dict .Values.global).clickstack).egress -}}
{{- $explicit := $cfg.tlsCaSecretName | default "" | toString | trim -}}
{{- if $explicit -}}
{{- $explicit -}}
{{- else -}}
{{- include "neuraltrust-platform.controlPlane.caSecretName" . -}}
{{- end -}}
{{- end }}

{{/*
Whether the egress OTLP exporter keeps the system root pool alongside ca_file.

Default true: one-knob caSecretName covers DataBridge + config-sync (often
chart-signed) and telemetry (often a public CA). Without the
system pool, ca_file replaces roots and public telemetry endpoints fail with
x509 unknown authority. Set global.clickstack.egress.tlsIncludeSystemCaCerts
false only for a closed private-PKI trust store.
*/}}
{{- define "neuraltrust-platform.clickstackEgress.includeSystemCaCerts" -}}
{{- $cfg := default dict (default dict (default dict .Values.global).clickstack).egress -}}
{{- if hasKey $cfg "tlsIncludeSystemCaCerts" -}}
  {{- if $cfg.tlsIncludeSystemCaCerts -}}true{{- else -}}false{{- end -}}
{{- else -}}
true
{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.clickstackEgress.image" -}}
{{- $cfg := default dict (default dict (default dict .Values.global).clickstack).egress -}}
{{- $img := default dict $cfg.image -}}
{{- include "neuraltrust-platform.collectorImage" (dict "repository" $img.repository "tag" $img.tag "global" .Values.global) -}}
{{- end }}

{{/*
OTel collector image. global.imageRegistry rewrites it only with
global.imageRegistryScope=all, so mirrors that still pull the collector from the
default registry keep doing so. A repository the operator changed always wins.
*/}}
{{- define "neuraltrust-platform.collectorImage" -}}
{{- $default := "europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/opentelemetry-collector-contrib" -}}
{{- $repo := .repository | default $default -}}
{{- $tag := .tag | default "0.167.0" -}}
{{- $global := default dict .global -}}
{{- if and (eq $repo $default) (eq (toString $global.imageRegistryScope) "all") -}}
{{- include "neuraltrust-platform.image" (dict "repository" $repo "tag" $tag "global" $global) -}}
{{- else -}}
{{- printf "%s:%s" $repo $tag -}}
{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.clickstack.otlpEnv" -}}
{{- /* Hybrid: plain OTLP to local egress (enrolment owns auth). */ -}}
OTEL_EXPORTER_OTLP_ENDPOINT: {{ include "neuraltrust-platform.clickstackEgress.otlpHTTPEndpoint" . | quote }}
OTEL_EXPORTER_OTLP_PROTOCOL: {{ include "neuraltrust-platform.clickstack.defaultProtocol" . | quote }}
OTEL_EXPORTER_OTLP_INSECURE: "true"
{{- end }}

{{/*
External-mode OTLP auth: mount the shared header from clickstack-collector-secrets
(same token the collector enforces on :4318). Stable name matches fullnameOverride.
*/}}
{{- define "neuraltrust-platform.clickstack.externalCollectorSecretName" -}}
clickstack-collector-secrets
{{- end }}

{{/*
The Secret holding the collector's receiver token, OTLP_AUTH_TOKEN, for a reader
outside the collector subchart: the in-cluster secrets generator's whenever it
is active, as the collector itself reads it.
*/}}
{{- define "neuraltrust-platform.clickstack.otlpTokenSecretName" -}}
{{- if eq (include "neuraltrust-platform.secretsGenerator.active" .) "true" -}}
{{- include "neuraltrust-platform.secretsGenerator.name" . -}}
{{- else -}}
{{- include "neuraltrust-platform.clickstack.externalCollectorSecretName" . -}}
{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.clickstack.externalOtlpHeadersEnv" -}}
{{- /* The in-cluster secrets generator owns the token, and derives this header
       from it, whenever it is active: the collector subchart's
       secrets-generator-spec.yaml contributes both for every external install. */}}
{{- $name := include "neuraltrust-platform.clickstack.externalCollectorSecretName" . -}}
{{- if eq (include "neuraltrust-platform.secretsGenerator.active" .) "true" -}}
{{- $name = include "neuraltrust-platform.secretsGenerator.name" . -}}
{{- end }}
- name: OTEL_EXPORTER_OTLP_HEADERS
  valueFrom:
    secretKeyRef:
      name: {{ $name | quote }}
      key: OTEL_EXPORTER_OTLP_HEADERS
{{- end }}

{{/*
Default OTLP endpoint for the platform's own services — control-plane-app,
control-plane-api, data-plane-api and firewall.

Each of those gates its whole OTel path on an endpoint being resolvable, so
without a default they render as uninstrumented. This is the derivation the
gateway, detector and watchdog charts already do, shared rather than copied.

Priority:
  1. global.observability.collector.endpoint — explicit, always wins.
  2. The in-release ClickStack collector, in external/saas, when
     global.observability.collector.autoDiscover is true (the default).
  3. Empty — the caller omits the OTel ConfigMap and its envFrom entirely.

Set autoDiscover=false to opt out. An empty `endpoint` cannot mean "opt out",
because empty is what the chart has always shipped as its default.

Hybrid is deliberately excluded: the control-plane components do not render
there, and the hybrid egress collector carries enrolment-scoped product
telemetry off-cluster — routing a deployment's own service logs through it
would export data that mode exists to keep on-box.
*/}}
{{- define "neuraltrust-platform.observability.defaultOtlpEndpoint" -}}
{{- $coll := default dict (default dict (default dict .Values.global).observability).collector -}}
{{- $explicit := $coll.endpoint | default "" | toString | trim -}}
{{- if $explicit -}}
{{- $explicit -}}
{{- else if eq (include "neuraltrust-platform.boolish" (dict "value" $coll.autoDiscover "default" true)) "true" -}}
{{- if eq (include "neuraltrust-platform.isExternal" .) "true" -}}
{{- include "neuraltrust-platform.clickstack.externalOtlpHTTPBaseEndpoint" . -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
Whether a workload sending to the derived endpoint must present the collector's
bearer token.

The in-release collector answers 401 on :4318 without `authorization=<token>`,
so an endpoint on its own buys nothing: the SDK exports, the collector rejects,
and the drop is invisible from both ends. True only when the endpoint was
derived — an operator who points these services at their own collector gets our
token nowhere near it.
*/}}
{{- define "neuraltrust-platform.observability.otlpNeedsAuth" -}}
{{- $coll := default dict (default dict (default dict .Values.global).observability).collector -}}
{{- if not ($coll.endpoint | default "" | toString | trim) -}}
{{- if eq (include "neuraltrust-platform.boolish" (dict "value" $coll.autoDiscover "default" true)) "true" -}}
{{- if eq (include "neuraltrust-platform.isExternal" .) "true" -}}true{{- end -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
The OTLP auth header env entry, emitted only when the derived in-release
collector is the destination. Renders nothing otherwise, so callers can include
it unconditionally.
*/}}
{{- define "neuraltrust-platform.observability.otlpHeadersEnv" -}}
{{- if eq (include "neuraltrust-platform.observability.otlpNeedsAuth" .) "true" -}}
{{- include "neuraltrust-platform.clickstack.externalOtlpHeadersEnv" . -}}
{{- end -}}
{{- end }}

{{/*
Custom corporate CA certificate trust helpers.
*/}}
{{- define "neuraltrust-platform.customCaCert.enabled" -}}
{{- /* Active when customCaCert is explicitly enabled with a Secret, or when
       global.controlPlane.caSecretName alone is set (hybrid one-knob CA). */ -}}
{{- if ne (include "neuraltrust-platform.controlPlane.caSecretName" .) "" -}}true{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.customCaCert.path" -}}
{{- $ca := (default dict (default dict .Values.global).customCaCert) -}}
{{- $ca.mountPath | default "/etc/ssl/certs/custom-ca.crt" -}}
{{- end }}

{{- define "neuraltrust-platform.customCaCert.volume" -}}
{{- $secret := include "neuraltrust-platform.controlPlane.caSecretName" . -}}
{{- $ca := (default dict (default dict .Values.global).customCaCert) -}}
{{- if $secret }}
- name: custom-ca-cert
  secret:
    secretName: {{ $secret | quote }}
    items:
    - key: {{ $ca.key | default "ca.crt" | quote }}
      path: ca.crt
{{- end }}
{{- end }}

{{- define "neuraltrust-platform.customCaCert.volumeMount" -}}
{{- if ne (include "neuraltrust-platform.controlPlane.caSecretName" .) "" }}
- name: custom-ca-cert
  mountPath: {{ include "neuraltrust-platform.customCaCert.path" . | quote }}
  subPath: ca.crt
  readOnly: true
{{- end }}
{{- end }}

{{/*
One file with the image's public roots plus the custom CA, for Python.

Go also reads the /etc/ssl/certs directory and Node adds NODE_EXTRA_CA_CERTS to
its own roots, so both trust public certificates next to the custom CA. Python's
requests and httpx trust only the file REQUESTS_CA_BUNDLE / SSL_CERT_FILE name:
pointed at the custom CA alone, they refuse every publicly signed endpoint (an
LLM provider, the hosted firewall). An init container that runs the pod's own
image joins the two files into an emptyDir, so it adds nothing to a registry
mirror.

A pod with a Python container that takes customCaCert.env renders all three:
bundleInit before any init container that uses the file, bundleVolume in its
volumes, and bundleVolumeMount in each such container.
*/}}
{{- define "neuraltrust-platform.customCaCert.bundlePath" -}}
/etc/neuraltrust/ca-bundle/ca-bundle.crt
{{- end }}

{{- define "neuraltrust-platform.customCaCert.bundleVolume" -}}
{{- if include "neuraltrust-platform.customCaCert.enabled" . }}
- name: ca-bundle
  emptyDir: {}
{{- end }}
{{- end }}

{{- define "neuraltrust-platform.customCaCert.bundleVolumeMount" -}}
{{- if include "neuraltrust-platform.customCaCert.enabled" . }}
- name: ca-bundle
  mountPath: {{ include "neuraltrust-platform.customCaCert.bundlePath" . | dir | quote }}
  readOnly: true
{{- end }}
{{- end }}

{{/*
  ctx              the subchart context
  image            the pod's own image, resolved
  pullPolicy       its pull policy
  securityContext  the main container's, when it fixes a user; the hardened
                   fields below win over it

Usage:
  {{- with include "neuraltrust-platform.customCaCert.bundleInit" (dict "ctx" . "image" $image "pullPolicy" $pull) }}
  {{- . | nindent 6 }}
  {{- end }}
*/}}
{{- define "neuraltrust-platform.customCaCert.bundleInit" -}}
{{- if include "neuraltrust-platform.customCaCert.enabled" .ctx -}}
{{- $hardened := dict "allowPrivilegeEscalation" false "readOnlyRootFilesystem" true "capabilities" (dict "drop" (list "ALL")) -}}
- name: ca-bundle
  image: {{ .image | quote }}
  imagePullPolicy: {{ .pullPolicy | default "IfNotPresent" }}
  command:
    - /bin/sh
    - -c
    - |
      set -eu
      CUSTOM={{ include "neuraltrust-platform.customCaCert.path" .ctx | quote }}
      BUNDLE={{ include "neuraltrust-platform.customCaCert.bundlePath" .ctx | quote }}
      SYSTEM=""
      for f in /etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/cert.pem; do
        if [ -s "$f" ]; then SYSTEM="$f"; break; fi
      done
      : > "$BUNDLE"
      if [ -n "$SYSTEM" ]; then
        cat "$SYSTEM" >> "$BUNDLE"
        # A PEM file may end without a newline, which would join two markers.
        echo >> "$BUNDLE"
      else
        echo "this image has no system CA bundle: only the custom CA is trusted" >&2
      fi
      cat "$CUSTOM" >> "$BUNDLE"
      echo "wrote $(grep -c 'BEGIN CERTIFICATE' "$BUNDLE") certificates to $BUNDLE"
  securityContext:
    {{- toYaml (mustMergeOverwrite (deepCopy (default dict .securityContext)) $hardened) | nindent 4 }}
  resources:
    requests:
      cpu: 10m
      memory: 16Mi
    limits:
      cpu: 100m
      memory: 64Mi
  volumeMounts:
    {{- include "neuraltrust-platform.customCaCert.volumeMount" .ctx | nindent 4 }}
    - name: ca-bundle
      mountPath: {{ include "neuraltrust-platform.customCaCert.bundlePath" .ctx | dir | quote }}
{{- end -}}
{{- end }}

{{- /* Usage: (dict "runtime" "go|python|node" "ctx" . ["skip" <extraEnv list>]).
       "python" points at the joined bundle, so the pod must also render
       customCaCert.bundleInit, bundleVolume and bundleVolumeMount.
       A name the operator already sets in the container's extraEnv is skipped:
       a duplicate `name:` in one env list fails `helm upgrade`. */ -}}
{{- define "neuraltrust-platform.customCaCert.env" -}}
{{- $ctx := .ctx -}}
{{- $skip := list -}}
{{- range (default list .skip) }}{{- if .name }}{{- $skip = append $skip .name }}{{- end }}{{- end -}}
{{- if ne (include "neuraltrust-platform.controlPlane.caSecretName" $ctx) "" }}
{{- $path := include "neuraltrust-platform.customCaCert.path" $ctx }}
{{- $runtime := .runtime | default "go" }}
{{- $names := list "SSL_CERT_FILE" }}
{{- if eq $runtime "node" }}{{- $names = list "NODE_EXTRA_CA_CERTS" }}
{{- else if eq $runtime "python" }}{{- $names = list "REQUESTS_CA_BUNDLE" "SSL_CERT_FILE" }}
{{- $path = include "neuraltrust-platform.customCaCert.bundlePath" $ctx }}
{{- end }}
{{- range $names }}
{{- if not (has . $skip) }}
- name: {{ . }}
  value: {{ $path | quote }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{- /* Evaluation Jobs are created by data-plane-api at runtime, so they get
       none of the Deployment's volumes or env. These tell the runner to mount
       the same CA into each Job and point SSL_CERT_FILE and REQUESTS_CA_BUNDLE
       at it. The Secret must exist in the Jobs namespace. */ -}}
{{- define "neuraltrust-platform.customCaCert.jobEnv" -}}
{{- with include "neuraltrust-platform.controlPlane.caSecretName" . }}
{{- $ca := (default dict (default dict $.Values.global).customCaCert) }}
- name: K8S_JOB_CUSTOM_CA_SECRET_NAME
  value: {{ . | quote }}
- name: K8S_JOB_CUSTOM_CA_SECRET_KEY
  value: {{ $ca.key | default "ca.crt" | quote }}
- name: K8S_JOB_CUSTOM_CA_MOUNT_PATH
  value: {{ include "neuraltrust-platform.customCaCert.path" $ | quote }}
{{- end }}
{{- end }}

{{/*
Cloud identity helpers.

`serviceAccount.annotationsBlock` is the one place the platform stamps a cloud
identity onto a ServiceAccount, and every workload ServiceAccount template calls
it — one that emits its own annotations verbatim leaves that workload without
the global role (the ClickHouse backup CronJob then cannot reach its bucket).
The key-generation hook ServiceAccounts in _keygen.tpl only talk to the
Kubernetes API and carry no cloud identity.
Explicit per-service annotations are merged last so they always win over the
global identity, which is what lets an operator run least-privilege per-service
roles with applyGlobally=false.
*/}}
{{- define "neuraltrust-platform.irsa.annotations" -}}
{{- $irsa := (default dict (default dict .Values.global).irsa) -}}
{{- if and $irsa.roleArn $irsa.applyGlobally }}
eks.amazonaws.com/role-arn: {{ $irsa.roleArn | quote }}
{{- end }}
{{- end }}

{{- define "neuraltrust-platform.serviceAccount.annotationsBlock" -}}
{{- $ctx := .ctx -}}
{{- $irsa := (default dict (default dict $ctx.Values.global).irsa) -}}
{{- $azure := (default dict (default dict $ctx.Values.global).azureIdentity) -}}
{{- $merged := dict -}}
{{- if and $irsa.roleArn $irsa.applyGlobally -}}
{{- $_ := set $merged "eks.amazonaws.com/role-arn" ($irsa.roleArn | toString) -}}
{{- end -}}
{{- /* Workload identity only: managed-identity and service-principal resolve
       through IMDS and env, and annotating for them would advertise a federation
       the identity does not have. The matching pod label is emitted by
       neuraltrust-platform.podLabels — both halves are required before the AKS
       webhook injects anything. */ -}}
{{- if and (eq ($azure.method | default "" | toString | trim) "workload-identity") $azure.applyGlobally ($azure.clientId | default "" | toString | trim) -}}
{{- $_ := set $merged "azure.workload.identity/client-id" ($azure.clientId | toString) -}}
{{- with $azure.tenantId | default "" | toString | trim -}}
{{- $_ := set $merged "azure.workload.identity/tenant-id" . -}}
{{- end -}}
{{- end -}}
{{- /* GKE Workload Identity needs only this annotation: the GKE metadata server
       answers ADC for any pod running as the ServiceAccount, with no pod label. */ -}}
{{- $gcp := (default dict (default dict $ctx.Values.global).gcpIdentity) -}}
{{- if and (eq ($gcp.method | default "" | toString | trim) "workload-identity") $gcp.applyGlobally ($gcp.serviceAccount | default "" | toString | trim) -}}
{{- $_ := set $merged "iam.gke.io/gcp-service-account" ($gcp.serviceAccount | toString | trim) -}}
{{- end -}}
{{- range $k, $v := (default dict .annotations) -}}
{{- $_ := set $merged $k $v -}}
{{- end -}}
{{- if $merged -}}
{{- toYaml $merged -}}
{{- end -}}
{{- end }}

{{/*
Watchdog enable gate at the umbrella level.
*/}}
{{- define "neuraltrust-platform.watchdogEnabled" -}}
{{- $wd := default dict .Values.watchdog -}}
{{- if $wd.enabled -}}true{{- end -}}
{{- end }}

{{/*
Global scheduling helpers.
*/}}
{{- define "neuraltrust-platform.nodeSelector" -}}
{{- $global := (default dict (default dict .ctx.Values.global).nodeSelector) -}}
{{- $local := default dict .local -}}
{{- $merged := merge (deepCopy $local) $global -}}
{{- with $merged }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "neuraltrust-platform.tolerations" -}}
{{- $global := (default (list) (default dict .ctx.Values.global).tolerations) -}}
{{- $local := default (list) .local -}}
{{- $merged := concat $global $local -}}
{{- with $merged }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/*
Pod hostAliases: global.hostAliases first, then the component's own list.
Lets a cluster pin a hostname to an IP (e.g. an Azure private endpoint)
without changing cluster DNS.
*/}}
{{- define "neuraltrust-platform.hostAliases" -}}
{{- $global := (default (list) (default dict .ctx.Values.global).hostAliases) -}}
{{- $local := default (list) .local -}}
{{- $merged := concat $global $local -}}
{{- with $merged }}
hostAliases:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/*
High-availability primitives shared by every workload.

All three resolve the same way: an explicit per-component value wins, then
`global.highAvailability`, then a safe built-in default. One global switch can
therefore raise the whole platform to a zone-redundant posture while a single
component still opts out locally.
*/}}

{{/*
Whether a PodDisruptionBudget should render for a component.
An explicit per-component `enabled` wins in BOTH directions, so a component can
opt out of a global enable.
Usage:
  {{- if eq (include "neuraltrust-platform.ha.pdbEnabled" (dict "ctx" . "local" $pdb)) "true" }}
*/}}
{{- define "neuraltrust-platform.ha.pdbEnabled" -}}
{{- $local := default dict .local -}}
{{- $global := default dict (default dict (default dict .ctx.Values.global).highAvailability).podDisruptionBudget -}}
{{- if hasKey $local "enabled" -}}
{{- if $local.enabled -}}true{{- end -}}
{{- else if $global.enabled -}}
true
{{- end -}}
{{- end -}}

{{/*
The budget itself — exactly one of maxUnavailable / minAvailable. Per-component
keys win over `global.highAvailability.podDisruptionBudget`; the last resort is
`maxUnavailable: 1`, which stays valid under an HPA.
Usage:
  {{- include "neuraltrust-platform.ha.pdbSpec" (dict "ctx" . "local" $pdb) | nindent 2 }}
*/}}
{{- define "neuraltrust-platform.ha.pdbSpec" -}}
{{- $local := default dict .local -}}
{{- $global := default dict (default dict (default dict .ctx.Values.global).highAvailability).podDisruptionBudget -}}
{{- if hasKey $local "maxUnavailable" -}}
maxUnavailable: {{ $local.maxUnavailable }}
{{- else if hasKey $local "minAvailable" -}}
minAvailable: {{ $local.minAvailable }}
{{- else if hasKey $global "maxUnavailable" -}}
maxUnavailable: {{ $global.maxUnavailable }}
{{- else if hasKey $global "minAvailable" -}}
minAvailable: {{ $global.minAvailable }}
{{- else -}}
maxUnavailable: 1
{{- end -}}
{{- end -}}

{{/*
Spread a component's replicas across zones and nodes.

`local` is a full override — a list of topologySpreadConstraints used verbatim.
Otherwise `global.highAvailability.topologySpread` generates one constraint per
topology key, carrying the component's own selector labels.

`whenUnsatisfiable` defaults to ScheduleAnyway, a preference rather than a
requirement, so this never blocks scheduling on a single-zone or single-node
cluster. Pass `labels` as rendered YAML of the pod selector labels.

Usage:
  {{- include "neuraltrust-platform.topologySpreadConstraints" (dict "ctx" . "local" .Values.dataPlane.topologySpreadConstraints "labels" (include "agentgateway.selectorLabels" .)) | nindent 6 }}
*/}}
{{- define "neuraltrust-platform.topologySpreadConstraints" -}}
{{- $local := default (list) .local -}}
{{- $cfg := default dict (default dict (default dict .ctx.Values.global).highAvailability).topologySpread -}}
{{- $labels := .labels -}}
{{- if $local -}}
topologySpreadConstraints:
  {{- toYaml $local | nindent 2 }}
{{- else if $cfg.enabled -}}
{{- $keys := default (list "topology.kubernetes.io/zone" "kubernetes.io/hostname") $cfg.topologyKeys -}}
{{- $skew := default 1 $cfg.maxSkew -}}
{{- $when := default "ScheduleAnyway" $cfg.whenUnsatisfiable -}}
topologySpreadConstraints:
{{- range $keys }}
  - maxSkew: {{ $skew }}
    topologyKey: {{ . }}
    whenUnsatisfiable: {{ $when }}
    labelSelector:
      matchLabels:
        {{- $labels | nindent 8 }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
Pod affinity / anti-affinity, merging `global.affinity` under a per-component
override. Same precedence and shape as the nodeSelector helper above.
*/}}
{{- define "neuraltrust-platform.affinity" -}}
{{- $global := default dict (default dict .ctx.Values.global).affinity -}}
{{- $local := default dict .local -}}
{{- $merged := merge (deepCopy $local) $global -}}
{{- with $merged }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "neuraltrust-platform.nodeSelectorMap" -}}
{{- $global := (default dict (default dict .ctx.Values.global).nodeSelector) -}}
{{- $local := default dict .local -}}
{{- merge (deepCopy $local) $global | toYaml -}}
{{- end -}}

{{- define "neuraltrust-platform.extraVolumes" -}}
{{- with .items }}
{{- toYaml . }}
{{- end }}
{{- end }}

{{- define "neuraltrust-platform.extraVolumeMounts" -}}
{{- with .items }}
{{- toYaml . }}
{{- end }}
{{- end }}

{{- define "neuraltrust-platform.appVersionEnv" -}}
{{- $tag := .tag | toString -}}
{{- if and $tag (ne $tag "") -}}
- name: APPLICATION_VERSION
  value: {{ $tag | quote }}
{{- end -}}
{{- end }}

{{/*
Monitoring CRDs (opt-in + capability gated).
*/}}
{{- define "neuraltrust-platform.monitoring.enabled" -}}
{{- $g := default dict .Values.global -}}
{{- $m := default dict $g.monitoring -}}
{{- if and $m.enabled (.Capabilities.APIVersions.Has "monitoring.coreos.com/v1") -}}
true
{{- end -}}
{{- end -}}

{{- define "neuraltrust-platform.monitoring.labels" -}}
app.kubernetes.io/managed-by: {{ .Release.Service | quote }}
app.kubernetes.io/instance: {{ .Release.Name | quote }}
app.kubernetes.io/part-of: neuraltrust-platform
{{- $g := default dict .Values.global -}}
{{- $m := default dict $g.monitoring -}}
{{- with $m.additionalLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "neuraltrust-platform.monitoring.interval" -}}
{{- $g := default dict .Values.global -}}
{{- $m := default dict $g.monitoring -}}
{{- default "30s" $m.interval -}}
{{- end -}}

{{- define "neuraltrust-platform.monitoring.alertLabels" -}}
{{- $g := default dict .Values.global -}}
{{- $m := default dict $g.monitoring -}}
{{- $labels := default dict $m.alertLabels -}}
{{- range $k, $v := $labels }}
{{ $k }}: {{ $v | quote }}
{{- end -}}
{{- end -}}

{{/*
Health probes block (opt-in-out).
*/}}
{{- define "neuraltrust-platform.healthProbes" -}}
{{- $cfg := default dict .cfg -}}
{{- $enabled := true -}}
{{- if hasKey $cfg "enabled" -}}{{- $enabled = $cfg.enabled -}}{{- end -}}
{{- if $enabled -}}
{{- $port := .port -}}
{{- $path := default "/health" .path -}}
{{- $live := default dict $cfg.liveness -}}
{{- $ready := default dict $cfg.readiness -}}
livenessProbe:
  httpGet:
    path: {{ default $path $live.path | quote }}
    port: {{ default $port $live.port }}
  initialDelaySeconds: {{ default 30 $live.initialDelaySeconds }}
  periodSeconds: {{ default 30 $live.periodSeconds }}
  timeoutSeconds: {{ default 5 $live.timeoutSeconds }}
  failureThreshold: {{ default 5 $live.failureThreshold }}
readinessProbe:
  httpGet:
    path: {{ default $path $ready.path | quote }}
    port: {{ default $port $ready.port }}
  initialDelaySeconds: {{ default 10 $ready.initialDelaySeconds }}
  periodSeconds: {{ default 10 $ready.periodSeconds }}
  timeoutSeconds: {{ default 3 $ready.timeoutSeconds }}
  failureThreshold: {{ default 3 $ready.failureThreshold }}
{{- end -}}
{{- end -}}

{{/*
PodDisruptionBudget spec block.
*/}}
{{- define "neuraltrust-platform.pdbSpec" -}}
{{- $cfg := default dict .cfg -}}
{{- if not (hasKey $cfg "minAvailable") -}}
  {{- if not (hasKey $cfg "maxUnavailable") -}}
    {{- $_ := set $cfg "minAvailable" 1 -}}
  {{- end -}}
{{- end -}}
{{- if hasKey $cfg "maxUnavailable" -}}
maxUnavailable: {{ $cfg.maxUnavailable }}
{{ else -}}
minAvailable: {{ $cfg.minAvailable }}
{{ end -}}
selector:
  matchLabels:
{{ toYaml .selectorLabels | indent 4 }}
{{- end -}}

{{/*
ConfigMap/Secret checksum annotations for Deployment restart-on-change (AUT-403).

Usage from a subchart pod template:
  annotations:
    {{- include "neuraltrust-platform.checksumAnnotations" (dict "context" . "files" (list "/env-configmap.yaml" "/secrets.yaml")) | nindent 8 }}

`files` are paths under the caller's `$.Template.BasePath`. For umbrella-owned
Secrets consumed via envFrom (hybrid `redis-secrets`), add
`checksum/redis-secrets` from `neuraltrust-platform.v2.hybridRedis.secretChecksum`
separately — BasePath cannot reach `templates/platform-secrets.yaml`.

Operator-owned `existingSecret` references are deliberately not checksummed:
the chart has no template content to hash, and a lookup-dependent annotation
would render differently under `helm template` / ArgoCD than under `helm upgrade`.
*/}}
{{- define "neuraltrust-platform.checksumAnnotations" -}}
{{- $ctx := .context -}}
{{- range .files -}}
checksum/{{ . | base | replace ".yaml" "" }}: {{ include (print $ctx.Template.BasePath .) $ctx | sha256sum }}
{{ end -}}
{{- end -}}

{{/*
================================================================================
Shared platform Secret (`platform-secrets`)
================================================================================
One Secret holds every cross-service application credential, replacing the
hand-duplicated per-service Secrets that silently drifted apart.

`platform-secrets` is the sole *generator* of these values. Legacy per-service
Secrets keep emitting them for one release so a rollback still finds them, but
no workload reads a legacy copy for a migrated key: consumers reference
`platform-secrets` through `neuraltrust-platform.secretRef`, and Kubernetes
gives an explicit `env` entry precedence over `envFrom`. Two independent
`resolveSecret` calls cannot agree on a freshly generated value (`lookup`
returns nothing during install), so a single generator is the only way to keep
both sides identical.

`neuraltrust-platform.platformSecret.registry` maps each logical key to the
legacy Secret it adopts from on upgrade, and to a `generate` policy:
  random  → generated when absent (chart owns the value)
  adopt   → only ever adopted; omitted when no source has it (operator owns it)
  install → generated on install only, adopted on upgrade. For a key that some
            existing installs are already using at an application default: a
            fresh install gets a real credential, while an upgrade leaves the
            key absent rather than rotating it out from under data already
            encrypted with that default (AUTH_SECRET_KEY).
  rsa     → like `random`, but emits a PEM RSA private key instead of an
            alphanumeric string, for keys an application parses as a keypair.

`requires` lists the install shapes that consume the key, and a key is emitted
when any of them is in play:
  external   → the full stack
  trustgate / trustguard / dataPlane → the product claims it in hybrid
  alertengine → the AlertEngine subchart is enabled in external mode. External
               alone must not mint its credentials when the subchart is off
               (`alertengine.enabled=false`); hybrid never deploys AlertEngine.
  mcpOAuth   → MCP OAuth resolved as active: external, and a signing key exists.
               On by default in external, but only once the key the app needs is
               available — external alone must not conjure credentials for a
               feature that cannot serve logins yet. External-only, because the
               authorization server is the control-plane app and hybrid uses the
               hosted platform instead.
  agentgatewayM2m → Admin API machine credentials are on: external/saas, and a
               key pair exists (generated, or one you supplied). The private
               half is adopt-only in this Secret; the chart's hook Job writes
               both halves into `agentgateway-m2m-keys` when it owns them.
  watchdog   → watchdog usage export is on. It calls the control-plane and
               data-plane APIs, so it needs their keys even in hybrid.
  saas       → deploymentMode=saas: this cluster serves data planes that live
               elsewhere, so it needs the enrolment and telemetry credentials
               that a purely in-cluster external install never issues.
A hybrid install therefore carries only the credentials its in-cluster services
actually read. Keys already present in a live `platform-secrets` are always
kept, so an upgrade never drops one an existing install may depend on.

Only credentials with a real consumer on this Secret belong here. An
operator-owned key that keeps its own dedicated Secret (third-party API keys,
client credential pairs) would just become a second copy nobody reads — the
drift this Secret exists to prevent.

`aliasOf` marks a key that must hold the same value as another key. Aliases are
resolved from their target rather than independently, which is what keeps
documented invariants (DATACORE_SERVICE_TOKEN == ENROLMENT_INTROSPECTION_TOKEN) true on a fresh install
too.

Notes on the cross-service keys that carry a constraint the row cannot express:

MCP_OAUTH_CLIENT_SECRET — the control-plane app is the MCP OAuth authorization
server and TrustGate a pre-registered confidential client, so this value has to
be byte identical on both sides or the token exchange fails. The app compares it
with a timing-safe equality check; TrustGate reads it as
MCP_DEFAULT_IDP_CLIENT_SECRET, so the two env names differ while the value does
not.

MCP_OAUTH_SIGNING_KEY — RS256 key for the tokens that server mints, and
adopt-only in this rendered Secret on purpose. The app loads it with
`importPKCS8`, while Helm's `genPrivateKey "rsa"` emits PKCS#1, so anything the
chart rendered would fail to parse. The in-cluster secrets generator, which can,
mints it into its `platform-secrets` (templates/secrets-generator.yaml); SECRETS.md
carries the `openssl genpkey` command. While it is absent the app mints an
ephemeral key per replica, which only works with one replica.

AGENTGATEWAY_M2M_PRIVATE_KEY — RS256 PKCS#8 key the app uses to sign Admin API
machine-credential tokens (ENG-1212). Adopt-only in this rendered Secret for the
same reason as MCP_OAUTH_SIGNING_KEY; the matching public half is
`global.agentgatewayM2m.publicKeys`, the hook-owned `agentgateway-m2m-keys`, or,
when the in-cluster secrets generator writes `platform-secrets`,
`ADMIN_M2M_PUBLIC_KEYS` derived there next to the private key.

AUTH_SECRET_KEY — encrypts SSO client secrets and SMTP credentials at rest
(scrypt into AES-256-GCM). Deliberately independent of AUTH_SECRET, which signs
sessions: one value for both signing and encryption is key reuse. Uses the
`install` policy because the app has a committed default, and replacing that
default on a live install would make every already-encrypted row undecryptable.

CONTROL_PLANE_TOKEN_SIGNING_KEY — signs control-plane-api tokens that carry
iss/aud/exp, separately from CONTROL_PLANE_JWT_SECRET. The app and the watchdog's
usage export mint with it, and control-plane-api verifies with it. Emitted only
when `neuraltrust-platform.controlPlaneTokenSigning.enabled` is on, so an install
it is off for carries no copy. Readers reference it `optional`: a missing key leaves
every service on the legacy token format, which still works.

DATACORE_SERVICE_TOKEN — DataBridge presents it as X-Service-Token on every
enrolment introspection and telemetry exchange, and DataCore compares it against
ENROLMENT_INTROSPECTION_TOKEN with a constant-time equality check. The two names
must therefore hold one value, which is what the alias guarantees; drifting them
apart 401s every agent connection with nothing wrong on either side.

TELEMETRY_JWT_PRIVATE_KEY_PEM — RS256 key DataCore mints aud=otlp-ingest access
tokens with, and publishes as JWKS for the ingest gateway to validate against.
Generated as PKCS#1, which is what `genPrivateKey "rsa"` emits and what
DataCore's parser accepts alongside PKCS#8 (unlike MCP_OAUTH_SIGNING_KEY, whose
consumer is PKCS#8-only and therefore needs a hook Job). Rotating it invalidates
every access token still in flight, so it is only ever generated when absent.
*/}}
{{- define "neuraltrust-platform.platformSecret.registry" -}}
SERVER_SECRET_KEY: {legacyName: agentgateway-secrets, legacyKey: SERVER_SECRET_KEY, generate: random, length: 64, requires: trustgate}
ADMIN_JWT_SECRET: {legacyName: trustguard-secrets, legacyKey: ADMIN_JWT_SECRET, generate: random, length: 64, requires: trustguard}
TRUSTGUARD_TOKEN_SIGNING_SECRET: {legacyName: trustguard-secrets, legacyKey: TRUSTGUARD_TOKEN_SIGNING_SECRET, generate: random, length: 64, requires: trustguard}
REDIS_EVENTS_SECRET: {legacyName: trustguard-secrets, legacyKey: REDIS_EVENTS_SECRET, generate: random, length: 64, requires: trustguard}
AUTH_JWT_HS256_SECRET: {legacyName: datacore-secrets, legacyKey: AUTH_JWT_HS256_SECRET, generate: random, length: 64, requires: external}
AUTH_JWT_SECRET: {legacyName: alertengine-secrets, legacyKey: AUTH_JWT_SECRET, generate: random, length: 64, requires: alertengine}
APP_ENCRYPTION_KEY: {legacyName: alertengine-secrets, legacyKey: APP_ENCRYPTION_KEY, generate: random, length: 32, requires: alertengine}
JWT_SECRET: {legacyName: firewall-secrets, legacyKey: JWT_SECRET, generate: random, length: 64, requires: firewall}
DATA_PLANE_JWT_SECRET: {legacyName: data-plane-jwt-secret, legacyKey: DATA_PLANE_JWT_SECRET, generate: random, length: 64, requires: external dataPlane watchdog}
CONTROL_PLANE_JWT_SECRET: {legacyName: control-plane-secrets, legacyKey: CONTROL_PLANE_JWT_SECRET, generate: random, length: 64, requires: external watchdog}
CONTROL_PLANE_TOKEN_SIGNING_KEY: {legacyName: control-plane-secrets, legacyKey: CONTROL_PLANE_TOKEN_SIGNING_KEY, generate: random, length: 64, requires: controlPlaneTokenSigning}
AUTH_SECRET: {legacyName: control-plane-secrets, legacyKey: AUTH_SECRET, generate: random, length: 64, requires: external}
MCP_OAUTH_CLIENT_SECRET: {legacyName: control-plane-secrets, legacyKey: MCP_OAUTH_CLIENT_SECRET, generate: random, length: 64, requires: mcpOAuth}
MCP_OAUTH_SIGNING_KEY: {legacyName: control-plane-secrets, legacyKey: MCP_OAUTH_SIGNING_KEY, generate: adopt, requires: mcpOAuth}
AGENTGATEWAY_M2M_PRIVATE_KEY: {legacyName: control-plane-secrets, legacyKey: AGENTGATEWAY_M2M_PRIVATE_KEY, generate: adopt, requires: agentgatewayM2m}
AUTH_SECRET_KEY: {legacyName: control-plane-secrets, legacyKey: AUTH_SECRET_KEY, generate: install, length: 64, requires: external}
ENROLMENT_INTROSPECTION_TOKEN: {legacyName: datacore-secrets, legacyKey: ENROLMENT_INTROSPECTION_TOKEN, generate: random, length: 64, requires: saas}
DATACORE_SERVICE_TOKEN: {legacyName: databridge-secrets, legacyKey: DATACORE_SERVICE_TOKEN, aliasOf: ENROLMENT_INTROSPECTION_TOKEN, requires: saas}
ENROLMENT_SIGNING_SECRET: {legacyName: datacore-secrets, legacyKey: ENROLMENT_SIGNING_SECRET, generate: random, length: 64, requires: saas}
{{- /* HS256 secret DataCore uses to mint config-sync credentials (POST
       /v1/admin/credentials). AgentGateway/TrustGuard admin verify the same
       value as CONFIG_SYNC_JWT_SECRET under AUTH_MODE=composite|signed. Without
       it the console's private-gateway wizard gets HTTP 501 "not implemented"
       the moment it asks DataCore for install tokens. */}}
CONFIG_SYNC_SIGNING_SECRET: {legacyName: datacore-secrets, legacyKey: CONFIG_SYNC_SIGNING_SECRET, generate: random, length: 64, requires: saas}
TELEMETRY_JWT_PRIVATE_KEY_PEM: {legacyName: datacore-secrets, legacyKey: TELEMETRY_JWT_PRIVATE_KEY_PEM, generate: rsa, requires: saas}
{{- end }}

{{/*
Registry keys pinned in values, as `KEY: value`: the per-service value paths that
fed the legacy Secrets, then `global.platformSecret.values`, which wins. Shared by
templates/shared-platform-secret.yaml and the secrets generator so both honour
the same pins. Returns YAML; pipe through fromYaml.

Several per-service paths accept either a plain credential or a
`{secretName, secretKey}` map pointing at an operator Secret. Only a scalar is a
value we can store, and b64enc aborts the whole render on a map or list, so those
shapes are treated as "not pinned here". A numeric credential still works:
`--set` yields an int, not a string.
*/}}
{{- define "neuraltrust-platform.platformSecret.explicit" -}}
{{- $ag := default dict (index .Values "agentgateway") }}
{{- $tg := default dict (index .Values "trustguard") }}
{{- $ae := default dict (index .Values "alertengine") }}
{{- $fwSecrets := default dict (default dict (default dict .Values.firewall).firewall).secrets }}
{{- $dpSecrets := default dict (default dict (default dict (index .Values "data-plane-api")).dataPlane).secrets }}
{{- $cpApiSecrets := default dict (default dict (default dict (index .Values "control-plane-api")).controlPlane).secrets }}
{{- $cpAppSecrets := default dict (default dict (default dict (index .Values "control-plane-app")).controlPlane).secrets }}
{{- $cp := merge (deepCopy $cpApiSecrets) $cpAppSecrets }}
{{- $candidates := dict
  "SERVER_SECRET_KEY" ($ag.serverSecretKey | default "")
  "ADMIN_JWT_SECRET" ($tg.adminJwtSecret | default "")
  "TRUSTGUARD_TOKEN_SIGNING_SECRET" ($tg.tokenSigningSecret | default "")
  "REDIS_EVENTS_SECRET" ($tg.redisEventsSecret | default "")
  "AUTH_JWT_SECRET" ($ae.authJwtSecret | default "")
  "APP_ENCRYPTION_KEY" ($ae.appEncryptionKey | default "")
  "JWT_SECRET" ($fwSecrets.jwtSecret | default "")
  "DATA_PLANE_JWT_SECRET" ($dpSecrets.dataPlaneJWTSecret | default "")
  "CONTROL_PLANE_JWT_SECRET" ($cp.controlPlaneJWTSecret | default "")
  "AUTH_SECRET" ($cp.authSecret | default "")
}}
{{- /* Direct escape hatch, highest precedence. */}}
{{- range $k, $v := (default dict (default dict (default dict .Values.global).platformSecret).values) }}
  {{- $_ := set $candidates $k $v }}
{{- end }}
{{- $explicit := dict }}
{{- range $k, $v := $candidates }}
  {{- if and $v (not (kindIs "map" $v)) (not (kindIs "slice" $v)) }}
    {{- $_ := set $explicit $k ($v | toString) }}
  {{- end }}
{{- end }}
{{- toYaml $explicit }}
{{- end }}

{{/*
Install shapes in play, as a space-separated list, so an install only carries the
registry credentials its services read (each row's `requires`). Shared by
templates/shared-platform-secret.yaml and the secrets generator.
*/}}
{{- define "neuraltrust-platform.platformSecret.shapes" -}}
{{- $shapes := list }}
{{- if eq (include "neuraltrust-platform.isExternal" .) "true" }}
  {{- $shapes = append $shapes "external" }}
{{- end }}
{{- /* saas is external plus a control plane for data planes elsewhere, so it
       carries the enrolment and telemetry credentials on top of the external
       set rather than instead of it. */}}
{{- if eq (include "neuraltrust-platform.isSaas" .) "true" }}
  {{- $shapes = append $shapes "saas" }}
{{- end }}
{{- range $product := list "trustgate" "trustguard" "dataPlane" }}
  {{- if eq (include "neuraltrust-platform.product.enabled" (dict "ctx" $ "product" $product)) "true" }}
    {{- $shapes = append $shapes $product }}
  {{- end }}
{{- end }}
{{- /* AlertEngine is external-only and opt-out via alertengine.enabled. Gate on
       the same condition as alertengine.deploy so hybrid / disabled installs
       do not mint AUTH_JWT_SECRET or APP_ENCRYPTION_KEY. */}}
{{- if and (eq (include "neuraltrust-platform.isExternal" .) "true") (default dict .Values.alertengine).enabled }}
  {{- $shapes = append $shapes "alertengine" }}
{{- end }}
{{- /* The firewall JWT key is only the chart's to mint when this release runs the
       firewall. An external firewall holds its own key, which every caller reads
       from global.firewall.existingSecret (or an operator-owned platform Secret);
       a chart-generated copy would match nothing and be read by nothing. */}}
{{- if eq (include "neuraltrust-platform.firewall.deploy" .) "true" }}
  {{- $shapes = append $shapes "firewall" }}
{{- end }}
{{- /* MCP OAuth is external-only: the authorization server is the control-plane
       app, which hybrid does not deploy. It also stays off until a signing key
       exists, so an install never carries a client secret for a feature the app
       cannot actually serve across replicas — generating a credential no workload
       can use is exactly the unused copy this Secret exists to avoid. */}}
{{- if eq (include "neuraltrust-platform.mcpOAuth.enabled" .) "true" }}
  {{- $shapes = append $shapes "mcpOAuth" }}
{{- end }}
{{- if eq (include "neuraltrust-platform.agentgatewayM2m.enabled" .) "true" }}
  {{- $shapes = append $shapes "agentgatewayM2m" }}
{{- end }}
{{- if eq (include "neuraltrust-platform.controlPlaneTokenSigning.enabled" .) "true" }}
  {{- $shapes = append $shapes "controlPlaneTokenSigning" }}
{{- end }}
{{- /* Watchdog usage export calls both the control-plane and data-plane APIs, so
       it needs their signing keys even in a hybrid install that hosts neither. */}}
{{- $wd := default dict .Values.watchdog }}
{{- if and $wd.enabled (default dict $wd.usageExport).enabled }}
  {{- $shapes = append $shapes "watchdog" }}
{{- end }}
{{- join " " $shapes }}
{{- end }}

{{/*
Whether control-plane tokens use the dedicated signing key
(global.controlPlaneTokenSigning.enabled). "true" or nothing.

  auto   (default) a first install, and `helm template`, which is what Argo CD
         and Flux's source rendering run. A `helm upgrade` turns it on only when
         the Secret the services read already holds the key: the install that
         created the key must keep signing with it, and a release that never had
         one is left as it was.
  true   on
  false  off

External mode only: in hybrid the control-plane API is hosted elsewhere, so a key
this release generated would match nothing.
*/}}
{{- define "neuraltrust-platform.controlPlaneTokenSigning.enabled" -}}
{{- if eq (include "neuraltrust-platform.isExternal" .) "true" -}}
{{- $raw := (default dict (default dict .Values.global).controlPlaneTokenSigning).enabled -}}
{{- if eq (toString (default "" $raw) | trim | lower) "auto" -}}{{- $raw = "" -}}{{- end -}}
{{- $mode := include "neuraltrust-platform.tristate" (dict "raw" $raw "path" "global.controlPlaneTokenSigning.enabled" "hint" "control-plane token signing") -}}
{{- $on := eq $mode "on" -}}
{{- if eq $mode "auto" -}}
  {{- if .Release.IsInstall -}}{{- $on = true -}}
  {{- else -}}
    {{- $ref := include "neuraltrust-platform.secretRef" (dict "ctx" . "logical" "CONTROL_PLANE_TOKEN_SIGNING_KEY") | fromYaml -}}
    {{- $live := lookup "v1" "Secret" .Release.Namespace $ref.name -}}
    {{- $on = hasKey (default dict (default dict $live).data) $ref.key -}}
  {{- end -}}
{{- end -}}
{{- if $on -}}true{{- end -}}
{{- end -}}
{{- end }}

{{/*
The `iss` values control-plane-api accepts on tokens signed with the dedicated
key, as a comma-separated list with blanks dropped. Defaults to the two minters
this chart can deploy: the app and the watchdog's usage export.
*/}}
{{- define "neuraltrust-platform.controlPlaneTokenSigning.allowedIssuers" -}}
{{- $cfg := default dict (default dict .Values.global).controlPlaneTokenSigning -}}
{{- $raw := $cfg.allowedIssuers | default "app,watchdog" | toString -}}
{{- $issuers := list -}}
{{- range $issuer := splitList "," $raw -}}
  {{- with trim $issuer }}{{- $issuers = append $issuers . }}{{- end -}}
{{- end -}}
{{- join "," $issuers -}}
{{- end }}

{{/*
MCP OAuth issuer, shared by the authorization server (the control-plane app) and
by TrustGate as its client. Both sides derive it from the same helper because a
mismatch is silent until TrustGate tries to fetch JWKS from an issuer nobody
serves. Derived from `global` alone, since a subchart cannot read a sibling's
values — so an install that moves the app off the default host has to set
global.mcpOAuth.issuer explicitly (full URL, including the path).
*/}}
{{- define "neuraltrust-platform.mcpOAuth.issuer" -}}
{{- $mcp := default dict (default dict .Values.global).mcpOAuth -}}
{{- $explicit := $mcp.issuer | default "" -}}
{{- if $explicit -}}
{{- trimSuffix "/" $explicit -}}
{{- else -}}
{{- $domain := include "neuraltrust-platform.domain" . -}}
{{- if not $domain -}}
{{- fail "global.mcpOAuth.enabled needs global.domain to build the issuer URL, or an explicit global.mcpOAuth.issuer" -}}
{{- end -}}
{{- $host := printf "app.%s" $domain -}}
{{- if eq (include "neuraltrust-platform.isOpenshift" .) "true" -}}
{{- $host = printf "control-plane-app.%s" $domain -}}
{{- end -}}
{{- printf "https://%s/api/mcp/oauth" $host -}}
{{- end -}}
{{- end }}

{{/*
Whether a credential is already available to this install, checked against the
same sources the shared Secret resolves from: an explicit pin in
`platformSecret.values`, the live `platform-secrets`, an operator-owned Secret,
and the legacy Secret the key used to live in.

A map or slice pin is ignored rather than treated as a value: that shape reaches
this helper when an operator nests keys under `platformSecret.values`, and
counting it as present would wire a ref to something the Secret never carries.

The generated hook Secret is deliberately not consulted. On upgrade the
generator re-reads it and leaves any live key in place, so asking "did the
operator supply one" stays a separate question from "does one exist".

Usage: {{ include "neuraltrust-platform.platformCredentialPresent" (dict "ctx" . "key" "MCP_OAUTH_SIGNING_KEY") }}
*/}}
{{- define "neuraltrust-platform.platformCredentialPresent" -}}
{{- $ctx := .ctx -}}
{{- $key := .key -}}
{{- $ps := default dict (default dict $ctx.Values.global).platformSecret -}}
{{- $pinned := index (default dict $ps.values) $key | default "" -}}
{{- /* `chartOwned`: the caller's key is one the generator mints. A
       `platform-secrets` the generator manages then holds the chart's own key,
       which must not read back as one the operator supplied. */ -}}
{{- $marker := include "neuraltrust-platform.secretsGenerator.marker" $ctx -}}
{{- if and $pinned (not (kindIs "map" $pinned)) (not (kindIs "slice" $pinned)) -}}
true
{{- else -}}
{{- $found := "" -}}
{{- range $name := (list "platform-secrets" ((default dict $ps.existingSecret).name | default "") "control-plane-secrets") -}}
{{- if and $name (not $found) -}}
{{- $live := lookup "v1" "Secret" $ctx.Release.Namespace $name -}}
{{- $managed := eq (index (default dict (default dict (default dict $live).metadata).annotations) $marker | default "") "managed" -}}
{{- if and $live $live.data (index $live.data $key) (not (and $.chartOwned $managed)) -}}
{{- $found = "true" -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $found -}}
{{- end -}}
{{- end }}

{{/*
Whether a stable MCP OAuth signing key is available to this install.

The app mints an ephemeral key per replica when the key is unset, so tokens one
replica signs fail JWKS verification against another. That makes "is a key
available" the real precondition for the feature, not the operator's intent.
*/}}
{{- define "neuraltrust-platform.mcpOAuth.signingKeyPresent" -}}
{{- include "neuraltrust-platform.platformCredentialPresent" (dict "ctx" . "key" "MCP_OAUTH_SIGNING_KEY" "chartOwned" (eq (include "neuraltrust-platform.secretsGenerator.ownsPlatform" .) "true")) -}}
{{- end }}

{{/*
The operator's intent for MCP OAuth, normalised to "on", "off" or "auto".
*/}}
{{- define "neuraltrust-platform.mcpOAuth.intent" -}}
{{- $mcp := default dict (default dict .Values.global).mcpOAuth -}}
{{- include "neuraltrust-platform.tristate" (dict "raw" $mcp.enabled "path" "global.mcpOAuth.enabled" "hint" "MCP OAuth") -}}
{{- end }}

{{/*
Whether the chart can actually deliver `MCP_OAUTH_CLIENT_SECRET` to both sides.

The app and TrustGate must hold the same client secret, and both read it from the
Secret `secretRef` resolves to. When the shared Secret is out of play — through
platformSecret.enabled=false, preserveExistingSecrets, or autoGenerateSecrets=false
— those refs fall back to legacy per-service Secrets that this chart never writes
this key into. The refs are `optional`, so the env is simply absent and the login
fails at request time with nothing pointing at the cause.

An operator-owned `existingSecret` is a separate case: it may well carry the key,
but the chart cannot see inside it, so it does not auto-enable on that basis.
*/}}
{{- define "neuraltrust-platform.mcpOAuth.clientSecretDeliverable" -}}
{{- $shared := default dict (default dict .Values.global).platformSecret -}}
{{- $existing := default dict $shared.existingSecret -}}
{{- if and (include "neuraltrust-platform.platformSecret.name" .) (not $existing.name) -}}
true
{{- end -}}
{{- end }}

{{/*
Callback origins the app will accept, shared by the app deployment and by
validate-values so the two cannot disagree about whether one exists.

Empty is dangerous rather than merely unset: the app treats an empty allowlist as
"any https origin", which turns the authorization-code redirect into an open
redirect. Callers must refuse to enable the feature without one.
*/}}
{{- define "neuraltrust-platform.mcpOAuth.allowedRedirectHosts" -}}
{{- $mcp := default dict (default dict .Values.global).mcpOAuth -}}
{{- $hosts := $mcp.allowedRedirectHosts | default "" -}}
{{- if $hosts -}}
{{- $hosts -}}
{{- else -}}
{{- $domain := include "neuraltrust-platform.domain" . -}}
{{- if $domain }}{{- printf "https://*.mcp.%s" $domain -}}{{- end -}}
{{- end -}}
{{- end }}

{{/*
Name of the hook-owned Secret holding the generated signing key. Deliberately
separate from `platform-secrets`: the generator runs as a pre-install hook, before
Helm has created any manifest, so writing into the chart-owned Secret would
collide with Helm's ownership metadata on a fresh install.
*/}}
{{- define "neuraltrust-platform.mcpOAuth.generatedSecretName" -}}
mcp-oauth-signing
{{- end }}

{{/*
Whether the chart generates the signing key itself, via the pre-install hook in
templates/mcp-oauth-signing-key.yaml.

On when nothing else provides a key, so a fresh external install gets MCP OAuth
with no operator action. Off as soon as the operator supplies one, leaving their
key untouched, and off when they set global.mcpOAuth.generateSigningKey=false to
own the key themselves.

Must not call mcpOAuth.enabled — that helper calls this one to decide whether a
key will exist.
*/}}
{{- define "neuraltrust-platform.mcpOAuth.generateSigningKey" -}}
{{- $mcp := default dict (default dict .Values.global).mcpOAuth -}}
{{- $wanted := true -}}
{{- if kindIs "bool" $mcp.generateSigningKey -}}{{- $wanted = $mcp.generateSigningKey -}}{{- end -}}
{{- if eq (include "neuraltrust-platform.mcpOAuth.intent" .) "off" -}}{{- $wanted = false -}}{{- end -}}
{{- /* No point minting a signing key when the client secret cannot reach both
       sides: the login would fail anyway, and the Job would leave a credential
       nobody reads. */ -}}
{{- if ne (include "neuraltrust-platform.mcpOAuth.clientSecretDeliverable" .) "true" -}}{{- $wanted = false -}}{{- end -}}
{{- /* TrustGate is the only client; a TrustGuard-only install has no use for the key. */ -}}
{{- if ne (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustgate")) "true" -}}{{- $wanted = false -}}{{- end -}}
{{- if and $wanted
      (eq (include "neuraltrust-platform.isExternal" .) "true")
      (ne (include "neuraltrust-platform.mcpOAuth.signingKeyPresent" .) "true") -}}
true
{{- end -}}
{{- end }}

{{/*
Where the app reads its signing key from. The generated Secret when the chart owns
the key, otherwise the usual shared-or-legacy resolution.

An operator who later pins their own key moves this reference to
`platform-secrets` and orphans the generated Secret. That is a key rotation and
invalidates tokens signed by the old key, which is why nothing does it implicitly.
*/}}
{{- define "neuraltrust-platform.mcpOAuth.signingKeyRef" -}}
{{- if and (eq (include "neuraltrust-platform.mcpOAuth.generateSigningKey" .) "true") (eq (include "neuraltrust-platform.secretsGenerator.ownsPlatform" .) "true") -}}
name: {{ include "neuraltrust-platform.secretsGenerator.name" . | quote }}
key: "MCP_OAUTH_SIGNING_KEY"
optional: true
{{- else if eq (include "neuraltrust-platform.mcpOAuth.generateSigningKey" .) "true" -}}
name: {{ include "neuraltrust-platform.mcpOAuth.generatedSecretName" . | quote }}
key: "MCP_OAUTH_SIGNING_KEY"
optional: true
{{- else -}}
{{- include "neuraltrust-platform.secretRef" (dict "ctx" . "logical" "MCP_OAUTH_SIGNING_KEY" "optional" true) -}}
{{- end -}}
{{- end }}

{{/*
Whether MCP OAuth is active. Three-state, because the operator's intent and the
material needed to honour it are separate questions:

  unset  → auto. On in external, because the chart generates the signing key when
           nothing else provides one. Off if the operator disabled the generator
           and supplied no key of their own.
  true   → required. Fails the render when no signing key is available, rather
           than silently serving logins that fail on half the replicas.
  false  → never.

Always off in hybrid: the authorization server is the control-plane app, which a
hybrid install does not deploy. An explicit `true` there is rejected by
validate-values with a message about the mode, so this helper stays silent.
*/}}
{{- define "neuraltrust-platform.mcpOAuth.enabled" -}}
{{- $intent := include "neuraltrust-platform.mcpOAuth.intent" . -}}
{{- $explicit := eq $intent "on" -}}
{{- if eq $intent "off" -}}
{{- else if ne (include "neuraltrust-platform.isExternal" .) "true" -}}
{{- else if ne (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustgate")) "true" -}}
{{- /* TrustGate is the only OAuth client; without it there is nothing to log in to. */ -}}
{{- if $explicit -}}
{{- fail "global.mcpOAuth.enabled=true requires TrustGate: it is the only client of the app's MCP authorization server, and global.products.trustgate=false leaves it out of this release. Drop global.mcpOAuth.enabled, or re-enable TrustGate." -}}
{{- end -}}
{{- /* Both sides must read one client secret from a Secret this chart writes. */ -}}
{{- else if ne (include "neuraltrust-platform.mcpOAuth.clientSecretDeliverable" .) "true" -}}
{{- if $explicit -}}
{{- fail "global.mcpOAuth.enabled=true cannot be honoured while the shared platform Secret is out of play: platformSecret.enabled=false, preserveExistingSecrets, autoGenerateSecrets=false, or an operator-owned platformSecret.existingSecret all leave MCP_OAUTH_CLIENT_SECRET pointing at a legacy Secret this chart never writes it into, so the app and TrustGate would never agree on a client secret and every login would fail. Enable the shared Secret, or add MCP_OAUTH_CLIENT_SECRET and MCP_OAUTH_SIGNING_KEY to your own Secret and wire them through extraEnv." -}}
{{- end -}}
{{- else if not (include "neuraltrust-platform.mcpOAuth.allowedRedirectHosts" .) -}}
{{- /* An empty allowlist means the app accepts a callback on any https origin. */ -}}
{{- if $explicit -}}
{{- fail "global.mcpOAuth.enabled=true needs a callback allowlist: with none the app accepts an OAuth redirect to ANY https origin, which hands the authorization code to whoever asks. Set global.mcpOAuth.allowedRedirectHosts (e.g. \"https://*.mcp.example.com\"), or set global.domain so it can be derived." -}}
{{- end -}}
{{- else if eq (include "neuraltrust-platform.mcpOAuth.signingKeyPresent" .) "true" -}}
true
{{- else if eq (include "neuraltrust-platform.mcpOAuth.generateSigningKey" .) "true" -}}
{{- /* The pre-install hook writes the key before any pod starts. */ -}}
true
{{- else if $explicit -}}
{{- fail "global.mcpOAuth.enabled=true needs an RS256 signing key, but global.mcpOAuth.generateSigningKey=false leaves the chart unable to create one: every app replica would sign with its own ephemeral key and MCP logins would fail JWKS verification. Either drop generateSigningKey=false to have the chart generate the key, or supply your own as global.platformSecret.values.MCP_OAUTH_SIGNING_KEY (see SECRETS.md)." -}}
{{- end -}}
{{- end }}

{{/*
TrustGate's built-in default identity provider for MCP consumers, with the
control-plane app as the OAuth2 authorization server. Lets an MCP consumer log in
without the operator standing up an identity provider first.

External only. A hybrid install has no control-plane app — it talks to the hosted
platform — so there is no in-cluster issuer to point at and no client secret the
two sides could agree on locally.

Only the MCP plane brokers these logins, so this stays an explicit env block on
that workload rather than joining the ConfigMap every agentgateway pod reads —
otherwise admin and proxy would advertise an IdP they hold no client secret for.

AUTHORIZE_URL / TOKEN_URL / JWKS_URL are deliberately left unset: TrustGate
derives them as {issuer}/authorize, /token and /jwks, which is what the app
serves.

Usage:
  {{- include "neuraltrust-platform.mcpDefaultIdpEnv" (dict "ctx" . "skip" .Values.mcp.extraEnv) | nindent 8 }}
*/}}
{{- define "neuraltrust-platform.mcpDefaultIdpEnv" -}}
{{- $ctx := .ctx -}}
{{- $skip := list -}}
{{- range (default list .skip) }}
  {{- if .name }}{{- $skip = append $skip .name }}{{- end }}
{{- end }}
{{- $mcp := default dict (default dict $ctx.Values.global).mcpOAuth -}}
{{- /* External only, and only once a signing key exists: in hybrid the
       authorization server is the hosted platform, not an app this chart deploys,
       so there is nothing in-cluster to point at and no shared client secret to
       agree on. */ -}}
{{- if eq (include "neuraltrust-platform.mcpOAuth.enabled" $ctx) "true" }}
{{- if not (has "MCP_DEFAULT_IDP_ISSUER" $skip) }}
- name: MCP_DEFAULT_IDP_ISSUER
  value: {{ include "neuraltrust-platform.mcpOAuth.issuer" $ctx | quote }}
{{- end }}
{{- if not (has "MCP_DEFAULT_IDP_CLIENT_ID" $skip) }}
- name: MCP_DEFAULT_IDP_CLIENT_ID
  value: {{ $mcp.clientId | default "trustgate" | quote }}
{{- end }}
{{- with $mcp.audience }}
{{- if not (has "MCP_DEFAULT_IDP_AUDIENCE" $skip) }}
- name: MCP_DEFAULT_IDP_AUDIENCE
  value: {{ . | quote }}
{{- end }}
{{- end }}
{{- with $mcp.scopes }}
{{- if not (has "MCP_DEFAULT_IDP_SCOPES" $skip) }}
- name: MCP_DEFAULT_IDP_SCOPES
  value: {{ . | quote }}
{{- end }}
{{- end }}
{{- /* Same value the app reads as MCP_OAUTH_CLIENT_SECRET. Optional so the pod
       still starts while an operator is mid-migration on the Secret. */}}
{{- if not (has "MCP_DEFAULT_IDP_CLIENT_SECRET" $skip) }}
- name: MCP_DEFAULT_IDP_CLIENT_SECRET
  valueFrom:
    secretKeyRef:
      {{- include "neuraltrust-platform.secretRef" (dict "ctx" $ctx "logical" "MCP_OAUTH_CLIENT_SECRET" "optional" true) | nindent 6 }}
{{- end }}
{{- end }}
{{- end }}

{{/*
AgentGateway Admin API machine credentials (`global.agentgatewayM2m`).

The control-plane app mints 5-minute admin tokens from a long-lived
client_id/client_secret pair (ENG-1212). It signs with an RSA private key;
TrustGate admin verifies with the matching public key. External/saas only —
hybrid deploys neither the Admin API nor the app that mints tokens.

Both sides share one issuer helper because a trailing slash on one side 401s
every service token. Helm cannot produce PKCS#8 RSA, so a pre-install hook
writes both halves into `agentgateway-m2m-keys` unless the operator supplies
the pair.

Usage:
  {{- include "neuraltrust-platform.agentgatewayM2m.appEnv" (dict "ctx" . "skip" $ownEnv) | nindent 8 }}
  {{- include "neuraltrust-platform.agentgatewayM2m.adminEnv" (dict "ctx" . "skip" .Values.controlPlane.extraEnv) | nindent 8 }}
*/}}
{{- define "neuraltrust-platform.agentgatewayM2m.intent" -}}
{{- $m2m := default dict (default dict .Values.global).agentgatewayM2m -}}
{{- include "neuraltrust-platform.tristate" (dict "raw" $m2m.enabled "path" "global.agentgatewayM2m.enabled" "hint" "Admin API machine credentials") -}}
{{- end }}

{{/*
Whether an operator-supplied private key is already available.
*/}}
{{- define "neuraltrust-platform.agentgatewayM2m.privateKeyPresent" -}}
{{- /* With no public key in values the pair is the chart's: the generator mints
       both halves into platform-secrets. */ -}}
{{- $chartOwned := and (eq (include "neuraltrust-platform.secretsGenerator.ownsPlatform" .) "true") (not (include "neuraltrust-platform.agentgatewayM2m.publicKeys" .)) -}}
{{- include "neuraltrust-platform.platformCredentialPresent" (dict "ctx" . "key" "AGENTGATEWAY_M2M_PRIVATE_KEY" "chartOwned" $chartOwned) -}}
{{- end }}

{{- define "neuraltrust-platform.agentgatewayM2m.publicKeys" -}}
{{- $m2m := default dict (default dict .Values.global).agentgatewayM2m -}}
{{- $m2m.publicKeys | default "" | toString | trim -}}
{{- end }}

{{- define "neuraltrust-platform.agentgatewayM2m.generatedSecretName" -}}
agentgateway-m2m-keys
{{- end }}

{{/*
Where the pair the chart mints is read from: `platform-secrets` when the
secrets generator writes it, else the keygen hook's own Secret.
*/}}
{{- define "neuraltrust-platform.agentgatewayM2m.keysSecretName" -}}
{{- if eq (include "neuraltrust-platform.secretsGenerator.ownsPlatform" .) "true" -}}
{{- include "neuraltrust-platform.secretsGenerator.name" . -}}
{{- else -}}
{{- include "neuraltrust-platform.agentgatewayM2m.generatedSecretName" . -}}
{{- end -}}
{{- end }}

{{/*
iss both sides stamp/verify. Empty when neither an explicit value nor
global.domain is available. Always trim a trailing slash: the two env vars
must be identical strings.
*/}}
{{- define "neuraltrust-platform.agentgatewayM2m.issuer" -}}
{{- $m2m := default dict (default dict .Values.global).agentgatewayM2m -}}
{{- $explicit := $m2m.issuer | default "" | toString | trim -}}
{{- if $explicit -}}
{{- trimSuffix "/" $explicit -}}
{{- else -}}
{{- $domain := include "neuraltrust-platform.domain" . -}}
{{- if $domain -}}
{{- $host := printf "app.%s" $domain -}}
{{- if eq (include "neuraltrust-platform.isOpenshift" .) "true" -}}
{{- $host = printf "control-plane-app.%s" $domain -}}
{{- end -}}
{{- printf "https://%s" $host -}}
{{- end -}}
{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.agentgatewayM2m.audience" -}}
{{- $m2m := default dict (default dict .Values.global).agentgatewayM2m -}}
{{- $m2m.audience | default "trustgate-admin" | toString | trim -}}
{{- end }}

{{- define "neuraltrust-platform.agentgatewayM2m.maxTokenTtl" -}}
{{- $m2m := default dict (default dict .Values.global).agentgatewayM2m -}}
{{- $m2m.maxTokenTtl | default "15m" | toString | trim -}}
{{- end }}

{{/*
Whether the chart generates the key pair itself.

Must not call agentgatewayM2m.enabled — that helper calls this one to decide
whether a pair will exist.
*/}}
{{- define "neuraltrust-platform.agentgatewayM2m.generateKeys" -}}
{{- $m2m := default dict (default dict .Values.global).agentgatewayM2m -}}
{{- $wanted := true -}}
{{- $raw := $m2m.generateKeys -}}
{{- if kindIs "bool" $raw -}}
{{- $wanted = $raw -}}
{{- else if not (kindIs "invalid" $raw) -}}
{{- $v := toString $raw | trim | lower -}}
{{- if has $v (list "false" "no" "off" "0") -}}{{- $wanted = false -}}
{{- else if has $v (list "true" "yes" "on" "1") -}}{{- $wanted = true -}}
{{- else -}}
{{- fail (printf "global.agentgatewayM2m.generateKeys must be true, false, or unset (got %q)" $raw) -}}
{{- end -}}
{{- end -}}
{{- if eq (include "neuraltrust-platform.agentgatewayM2m.intent" .) "off" -}}{{- $wanted = false -}}{{- end -}}
{{- /* An operator-supplied half means they own the pair; minting the other
       half would sign with a key TrustGate does not verify, or verify a key
       the app does not hold. */ -}}
{{- if eq (include "neuraltrust-platform.agentgatewayM2m.privateKeyPresent" .) "true" -}}{{- $wanted = false -}}{{- end -}}
{{- if include "neuraltrust-platform.agentgatewayM2m.publicKeys" . -}}{{- $wanted = false -}}{{- end -}}
{{- if not (include "neuraltrust-platform.agentgatewayM2m.issuer" .) -}}{{- $wanted = false -}}{{- end -}}
{{- if ne (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustgate")) "true" -}}{{- $wanted = false -}}{{- end -}}
{{- if and $wanted (eq (include "neuraltrust-platform.isExternal" .) "true") -}}
true
{{- end -}}
{{- end }}

{{/*
On when the feature will actually work: external/saas, an issuer, and a key
pair that will exist by the time pods start.
*/}}
{{- define "neuraltrust-platform.agentgatewayM2m.enabled" -}}
{{- $intent := include "neuraltrust-platform.agentgatewayM2m.intent" . -}}
{{- if eq $intent "off" -}}
{{- else if ne (include "neuraltrust-platform.isExternal" .) "true" -}}
{{- if eq $intent "on" -}}
{{- fail "global.agentgatewayM2m.enabled requires global.deploymentMode=external or saas: the Admin API and the control-plane app that mints machine-credential tokens are not deployed in hybrid." -}}
{{- end -}}
{{- else if ne (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustgate")) "true" -}}
{{- if eq $intent "on" -}}
{{- fail "global.agentgatewayM2m.enabled=true requires TrustGate: the credentials authenticate to its Admin API, and global.products.trustgate=false leaves it out of this release. Drop global.agentgatewayM2m.enabled, or re-enable TrustGate." -}}
{{- end -}}
{{- else if not (include "neuraltrust-platform.agentgatewayM2m.issuer" .) -}}
{{- if eq $intent "on" -}}
{{- fail "global.agentgatewayM2m.enabled=true needs an issuer: set global.agentgatewayM2m.issuer to the app's public URL, or set global.domain so it can be derived as https://app.<domain>." -}}
{{- end -}}
{{- else -}}
{{- $private := eq (include "neuraltrust-platform.agentgatewayM2m.privateKeyPresent" .) "true" -}}
{{- $public := include "neuraltrust-platform.agentgatewayM2m.publicKeys" . -}}
{{- $generate := eq (include "neuraltrust-platform.agentgatewayM2m.generateKeys" .) "true" -}}
{{- if and $private (not $public) (not $generate) -}}
{{- fail "global.agentgatewayM2m: AGENTGATEWAY_M2M_PRIVATE_KEY is set but global.agentgatewayM2m.publicKeys is empty. TrustGate cannot verify tokens without the matching public key; supply both halves, or drop the private key and leave generateKeys on." -}}
{{- else if and $public (not $private) (not $generate) -}}
{{- fail "global.agentgatewayM2m.publicKeys is set but AGENTGATEWAY_M2M_PRIVATE_KEY is missing. The app cannot sign tokens without the matching private key; pin it via global.platformSecret.values.AGENTGATEWAY_M2M_PRIVATE_KEY (see SECRETS.md)." -}}
{{- else if or $generate (and $private $public) -}}
true
{{- else if eq $intent "on" -}}
{{- fail "global.agentgatewayM2m.enabled=true needs an RSA key pair, but generateKeys=false leaves the chart unable to create one: the Credentials tab would stay disabled and every service token would 401. Either drop generateKeys=false, or supply both AGENTGATEWAY_M2M_PRIVATE_KEY and global.agentgatewayM2m.publicKeys (see SECRETS.md)." -}}
{{- end -}}
{{- end -}}
{{- end }}

{{- define "neuraltrust-platform.agentgatewayM2m.privateKeyRef" -}}
{{- if eq (include "neuraltrust-platform.agentgatewayM2m.generateKeys" .) "true" -}}
name: {{ include "neuraltrust-platform.agentgatewayM2m.keysSecretName" . | quote }}
key: "AGENTGATEWAY_M2M_PRIVATE_KEY"
{{- else -}}
{{- include "neuraltrust-platform.secretRef" (dict "ctx" . "logical" "AGENTGATEWAY_M2M_PRIVATE_KEY" "optional" true) -}}
{{- end -}}
{{- end }}

{{/*
Env the control-plane app needs to mint machine-credential tokens.
*/}}
{{- define "neuraltrust-platform.agentgatewayM2m.appEnv" -}}
{{- $ctx := .ctx -}}
{{- $skip := list -}}
{{- range (default list .skip) }}
  {{- $skip = append $skip . }}
{{- end }}
{{- if eq (include "neuraltrust-platform.agentgatewayM2m.enabled" $ctx) "true" }}
{{- if not (has "AGENTGATEWAY_M2M_PRIVATE_KEY" $skip) }}
- name: AGENTGATEWAY_M2M_PRIVATE_KEY
  valueFrom:
    secretKeyRef:
      {{- include "neuraltrust-platform.agentgatewayM2m.privateKeyRef" $ctx | nindent 6 }}
{{- end }}
{{- if not (has "AGENTGATEWAY_M2M_ISSUER" $skip) }}
- name: AGENTGATEWAY_M2M_ISSUER
  value: {{ include "neuraltrust-platform.agentgatewayM2m.issuer" $ctx | quote }}
{{- end }}
{{- if not (has "AGENTGATEWAY_M2M_AUDIENCE" $skip) }}
- name: AGENTGATEWAY_M2M_AUDIENCE
  value: {{ include "neuraltrust-platform.agentgatewayM2m.audience" $ctx | quote }}
{{- end }}
{{- $kid := (default dict (default dict $ctx.Values.global).agentgatewayM2m).keyId | default "" | toString | trim }}
{{- if and $kid (not (has "AGENTGATEWAY_M2M_KEY_ID" $skip)) }}
- name: AGENTGATEWAY_M2M_KEY_ID
  value: {{ $kid | quote }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Env TrustGate admin needs to verify those tokens. Proxy and MCP never serve
the Admin API, so this stays off those workloads.
*/}}
{{- define "neuraltrust-platform.agentgatewayM2m.adminEnv" -}}
{{- $ctx := .ctx -}}
{{- $skip := list -}}
{{- range (default list .skip) }}
  {{- if .name }}{{- $skip = append $skip .name }}{{- end }}
{{- end }}
{{- if eq (include "neuraltrust-platform.agentgatewayM2m.enabled" $ctx) "true" }}
{{- if not (has "ADMIN_M2M_PUBLIC_KEYS" $skip) }}
- name: ADMIN_M2M_PUBLIC_KEYS
{{- if eq (include "neuraltrust-platform.agentgatewayM2m.generateKeys" $ctx) "true" }}
  valueFrom:
    secretKeyRef:
      name: {{ include "neuraltrust-platform.agentgatewayM2m.keysSecretName" $ctx | quote }}
      key: "ADMIN_M2M_PUBLIC_KEYS"
{{- else }}
  value: {{ include "neuraltrust-platform.agentgatewayM2m.publicKeys" $ctx | quote }}
{{- end }}
{{- end }}
{{- if not (has "ADMIN_M2M_ISSUER" $skip) }}
- name: ADMIN_M2M_ISSUER
  value: {{ include "neuraltrust-platform.agentgatewayM2m.issuer" $ctx | quote }}
{{- end }}
{{- if not (has "ADMIN_M2M_AUDIENCE" $skip) }}
- name: ADMIN_M2M_AUDIENCE
  value: {{ include "neuraltrust-platform.agentgatewayM2m.audience" $ctx | quote }}
{{- end }}
{{- if not (has "ADMIN_M2M_MAX_TOKEN_TTL" $skip) }}
- name: ADMIN_M2M_MAX_TOKEN_TTL
  value: {{ include "neuraltrust-platform.agentgatewayM2m.maxTokenTtl" $ctx | quote }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Name of the Secret that holds the shared platform credentials.
Empty when the shared Secret is not in play, which tells `secretRef` to fall
back to the legacy per-service Secret.
*/}}
{{- define "neuraltrust-platform.platformSecret.name" -}}
{{- $global := default dict .Values.global -}}
{{- $shared := default dict $global.platformSecret -}}
{{- $existing := default dict $shared.existingSecret -}}
{{- $enabled := true -}}
{{- if hasKey $shared "enabled" }}{{- $enabled = $shared.enabled }}{{- end }}
{{- /* With preserveExistingSecrets the operator pre-creates the per-service
       Secrets, so redirecting consumers would point them at a Secret nobody
       created. Keep the legacy contract for those installs. */}}
{{- if $global.preserveExistingSecrets }}{{- $enabled = false }}{{- end }}
{{- /* Same reasoning for autoGenerateSecrets=false: the chart mints nothing, so
       there is no `platform-secrets` to point at. An operator-supplied Secret is
       exempt — they created it themselves, so it exists either way. */}}
{{- if and (not $existing.name) (ne (include "neuraltrust-platform.autoGenerateSecrets" .) "true") }}
  {{- $enabled = false }}
{{- end }}
{{- /* With the in-cluster generator the shared credentials live in its Secret,
       which no render can rotate (templates/_secrets_generator.tpl). */}}
{{- if not $enabled }}
{{- else if $existing.name }}{{- $existing.name -}}
{{- else if eq (include "neuraltrust-platform.secretsGenerator.active" .) "true" -}}{{- include "neuraltrust-platform.secretsGenerator.name" . -}}
{{- else -}}platform-secrets{{- end }}
{{- end }}

{{/*
Resolve a logical shared-secret key to the `name`/`key` pair a `secretKeyRef`
needs. Returns the shared Secret when it is in play, else the legacy
per-service Secret, so the same call site works before and after migration.

Usage:
  valueFrom:
    secretKeyRef:
      {{- include "neuraltrust-platform.secretRef" (dict "ctx" . "logical" "SERVER_SECRET_KEY") | nindent 6 }}
*/}}
{{- define "neuraltrust-platform.secretRef" -}}
{{- $ctx := .ctx -}}
{{- $logical := .logical -}}
{{- $registry := fromYaml (include "neuraltrust-platform.platformSecret.registry" $ctx) -}}
{{- $entry := index $registry $logical -}}
{{- if not $entry }}{{- fail (printf "neuraltrust-platform.secretRef: unknown logical secret %q" $logical) }}{{- end }}
{{- $shared := include "neuraltrust-platform.platformSecret.name" $ctx -}}
{{- if $shared -}}
name: {{ $shared | quote }}
key: {{ $logical | quote }}
{{- else -}}
name: {{ $entry.legacyName | quote }}
key: {{ $entry.legacyKey | quote }}
{{- end }}
{{- if .optional }}
optional: true
{{- end }}
{{- end }}

{{/*
Emit `env` entries sourcing shared credentials from `platform-secrets`.

Services whose Deployment `envFrom`s a legacy per-service Secret still receive
the legacy copy of a migrated key. An explicit `env` entry takes precedence over
`envFrom` in Kubernetes, so adding one here makes `platform-secrets` the value
the container actually sees, while the legacy Secret stays in place for rollback.

Emits nothing when the shared Secret is not in play, leaving those installs on
the legacy contract unchanged.

Usage:
  {{- include "neuraltrust-platform.platformSecretEnv" (dict "ctx" . "keys" (dict "AUTH_JWT_SECRET" "AUTH_JWT_SECRET") "skip" .Values.extraEnv) | nindent 8 }}

  keys: envVarName → logical shared key
  skip: optional list of `{name: ...}` env entries (e.g. an operator's extraEnv)
        whose names must not be emitted, so an operator override still wins and
        the Deployment never carries a duplicate env name.
*/}}
{{- define "neuraltrust-platform.platformSecretEnv" -}}
{{- $ctx := .ctx -}}
{{- $skip := list -}}
{{- range (default list .skip) }}
  {{- if .name }}{{- $skip = append $skip .name }}{{- end }}
{{- end }}
{{- if include "neuraltrust-platform.platformSecret.name" $ctx }}
{{- range $envName, $logical := .keys }}
{{- if not (has $envName $skip) }}
- name: {{ $envName }}
  valueFrom:
    secretKeyRef:
      {{- include "neuraltrust-platform.secretRef" (dict "ctx" $ctx "logical" $logical) | nindent 6 }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Bounded wait-for-ClickHouse initContainer (AUT-409).

On a clean install the ClickHouse-dependent workloads race `clickhouse-0` and
CrashLoopBackOff two or three times before ClickHouse accepts connections. The
install converges either way, so this is first-boot noise rather than a functional
failure — but it makes a healthy install look broken.

Parameterised on host and port because `.Values.infrastructure` is an umbrella key
and is not visible from inside a subchart (no subchart reads it), and each subchart
carries its own ClickHouse block in a different shape: datacore and alertengine use
`clickhouse.host` + `clickhouse.nativePort`, the ClickStack collector an endpoint URL.
So each caller passes its own resolved host/port.

Shell-based TCP probe rather than clickhouse-client: it needs no credentials, which
keeps this out of the way of both password and IAM auth. Bounded at ~5 minutes so a
wrong or unreachable endpoint fails with a readable message instead of hanging a
rollout forever — the failure mode the issue explicitly asked to avoid.

Image follows the wait-for-postgresql precedent in control-plane-api: a pinned,
mirrored image resolved through the shared registry helper. It must stay the same
clickhouse-server tag as `clickhouse.image.tag`, so an operator mirroring images for
a private registry copies one tag and IfNotPresent makes the wait free. The tag is a
chWaitTag variable assignment so scripts/bump-images.sh and the bump-images
workflow rewrite it together with `clickhouse.image.tag`; an inline literal is
invisible to both and drifts.

Usage:
  {{- include "neuraltrust-platform.clickhouse.waitInit" (dict "host" "clickhouse" "port" 9000 "global" .Values.global) | nindent 6 }}
*/}}
{{- define "neuraltrust-platform.clickhouse.waitInit" -}}
{{- $host := .host | toString -}}
{{- $port := .port | toString -}}
{{- $chWaitTag := "26.11.33" -}}
{{- if and $host $port -}}
- name: wait-for-clickhouse
  image: {{ include "neuraltrust-platform.image" (dict "repository" "europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/clickhouse-server" "tag" $chWaitTag "global" .global) | quote }}
  imagePullPolicy: IfNotPresent
  command:
    - /bin/bash
    - -c
    - |
      set -u
      HOST={{ $host | quote }}
      PORT={{ $port | quote }}
      ATTEMPTS=60
      i=0
      until timeout 2 bash -c "cat < /dev/null > /dev/tcp/${HOST}/${PORT}" 2>/dev/null; do
        i=$((i+1))
        if [ "$i" -ge "$ATTEMPTS" ]; then
          echo "ClickHouse at ${HOST}:${PORT} still unreachable after $((ATTEMPTS*5))s; giving up so the failure is visible rather than hanging." >&2
          exit 1
        fi
        echo "waiting for ClickHouse at ${HOST}:${PORT} (${i}/${ATTEMPTS})"
        sleep 5
      done
      echo "ClickHouse at ${HOST}:${PORT} is accepting connections"
  securityContext:
    allowPrivilegeEscalation: false
    readOnlyRootFilesystem: true
    capabilities:
      drop: ["ALL"]
{{- end -}}
{{- end -}}

{{/*
Init container that waits for the chart's own PostgreSQL before a Postgres client
starts. On a fresh install the clients otherwise race it: TrustGate's startup probe
allows 150 s, and when PostgreSQL lands on a node the autoscaler is still adding,
the kubelet restarts them several times before the database accepts connections.

Renders only when this release runs PostgreSQL itself
(neuraltrust-platform.postgresql.deploy) and the client points at it: no
global.postgresql.host, and no per-service host other than the in-cluster Service.
A managed database renders nothing, so those installs are unchanged.

Same image as the PostgreSQL it waits for (global.postgresql.image, visible from
every subchart), so a registry mirror needs nothing extra and IfNotPresent makes the
pull free. pg_isready needs no credentials, so it works under every auth mode.
Bounded at ~5 minutes so a PostgreSQL that never comes up fails with a readable
message instead of hanging the rollout. pgWaitTag is the fallback when values carry
no tag; scripts/bump-images.sh and the bump-images workflow rewrite it with the
in-cluster postgres tag.

  ctx   the subchart context
  host  the client's own database host override, if it has one

Usage:
  {{- include "neuraltrust-platform.postgresql.waitInit" (dict "ctx" . "host" .Values.database.host) | nindent 6 }}
*/}}
{{- define "neuraltrust-platform.postgresql.waitInit" -}}
{{- $ctx := .ctx -}}
{{- $pg := default dict (default dict $ctx.Values.global).postgresql -}}
{{- $localHost := .host | default "" | toString | trim -}}
{{- $service := "control-plane-postgresql" -}}
{{- if and
  (eq (include "neuraltrust-platform.postgresql.deploy" $ctx) "true")
  (not ($pg.host | default "" | toString | trim))
  (or (not $localHost) (eq $localHost $service))
-}}
{{- $img := default dict $pg.image -}}
{{- $pgWaitTag := "17.12-alpine" -}}
- name: wait-for-postgresql
  image: {{ include "neuraltrust-platform.image" (dict "repository" ($img.repository | default "europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/postgres") "tag" ($img.tag | default $pgWaitTag) "global" $ctx.Values.global) | quote }}
  imagePullPolicy: {{ $img.pullPolicy | default "IfNotPresent" }}
  command:
    - /bin/sh
    - -c
    - |
      HOST={{ $service | quote }}
      PORT={{ $pg.port | default 5432 | toString | quote }}
      ATTEMPTS=60
      i=0
      until pg_isready -h "$HOST" -p "$PORT" -t 2 >/dev/null 2>&1; do
        i=$((i+1))
        if [ "$i" -ge "$ATTEMPTS" ]; then
          echo "PostgreSQL at ${HOST}:${PORT} still not ready after $((ATTEMPTS*5))s; giving up so the failure is visible rather than hanging." >&2
          exit 1
        fi
        echo "waiting for PostgreSQL at ${HOST}:${PORT} (${i}/${ATTEMPTS})"
        sleep 5
      done
      echo "PostgreSQL at ${HOST}:${PORT} is accepting connections"
  securityContext:
    allowPrivilegeEscalation: false
    readOnlyRootFilesystem: true
    capabilities:
      drop: ["ALL"]
{{- end -}}
{{- end -}}

{{/*
Init container that waits for the chart's own Redis before a client that exits
when it cannot reach it. TrustGuard does: on a fresh install it otherwise
restarts until the Redis pod is ready.

Renders only when this release runs Redis (global.redis.deploy) and the client
points at it: no global.redis.host or existingSecret, and no per-service host
other than the in-cluster Service. A Redis you run renders nothing, so those
installs are unchanged.

Runs the client's own image, which must have bash and timeout, so a registry
mirror needs nothing extra. It sends PING rather than only opening the port, and
takes a NOAUTH reply as up. Bounded at ~5 minutes so a Redis that never comes up
fails with a readable message instead of hanging the rollout.

  ctx         the subchart context
  redis       the client's own redis block
  image       the client's image, resolved
  pullPolicy  its pull policy
  skip        the client's extraEnv: a REDIS_HOST there points elsewhere

Usage:
  {{- with include "neuraltrust-platform.redis.waitInit" (dict "ctx" . "redis" .Values.redis "image" $img "pullPolicy" .Values.image.pullPolicy "skip" .Values.dataPlane.extraEnv) }}
  {{- . | nindent 6 }}
  {{- end }}
*/}}
{{- define "neuraltrust-platform.redis.waitInit" -}}
{{- $ctx := .ctx -}}
{{- $global := default dict (default dict $ctx.Values.global).redis -}}
{{- $local := default dict .redis -}}
{{- $service := "redis" -}}
{{- $globalHost := $global.host | default "" | toString | trim -}}
{{- $localHost := $local.host | default "" | toString | trim -}}
{{- $overridden := false -}}
{{- range (default list .skip) }}{{- if eq (.name | default "") "REDIS_HOST" }}{{- $overridden = true }}{{- end }}{{- end -}}
{{- if and
  (ne (include "neuraltrust-platform.redis.external" $ctx) "true")
  (or (not $globalHost) (eq $globalHost $service))
  (or (not $localHost) (eq $localHost $service))
  (not (default dict $global.existingSecret).name)
  (not $local.iamAuth)
  (not $overridden)
-}}
{{- $port := include "neuraltrust-platform.redis.port" (dict "ctx" $ctx "port" $local.port) -}}
{{- if eq (include "neuraltrust-platform.isHybrid" $ctx) "true" -}}
{{- $port = include "neuraltrust-platform.v2.hybridRedis.port" $ctx -}}
{{- end -}}
- name: wait-for-redis
  image: {{ .image | quote }}
  imagePullPolicy: {{ .pullPolicy | default "IfNotPresent" }}
  command:
    - /bin/bash
    - -c
    - |
      export HOST={{ $service | quote }}
      export PORT={{ $port | toString | quote }}
      ATTEMPTS=60
      i=0
      until timeout 2 bash -c 'exec 3<>"/dev/tcp/${HOST}/${PORT}" && printf "PING\r\n" >&3 && read -r reply <&3 && [[ "$reply" == +PONG* || "$reply" == -NOAUTH* ]]' 2>/dev/null; do
        i=$((i+1))
        if [ "$i" -ge "$ATTEMPTS" ]; then
          echo "Redis at ${HOST}:${PORT} still not ready after $((ATTEMPTS*5))s; giving up so the failure is visible rather than hanging." >&2
          exit 1
        fi
        echo "waiting for Redis at ${HOST}:${PORT} (${i}/${ATTEMPTS})"
        sleep 5
      done
      echo "Redis at ${HOST}:${PORT} is answering"
  securityContext:
    allowPrivilegeEscalation: false
    readOnlyRootFilesystem: true
    capabilities:
      drop: ["ALL"]
  resources:
    requests:
      cpu: 10m
      memory: 16Mi
    limits:
      cpu: 100m
      memory: 64Mi
{{- end -}}
{{- end -}}

{{/*
Bounded init container that waits until an in-cluster HTTP endpoint answers 2xx.

Written for the saas ClickStack ingest gateway: its OIDC authenticator fetches
the issuer's discovery document once, at start. When the gateway starts before
DataCore serves it, the collector exits and the pod restarts under
CrashLoopBackOff, so OTLP from remote data planes is refused until a restart
lands after DataCore is up.

Only plain http:// URLs render a wait. An https:// endpoint renders nothing, so
the caller is unchanged: busybox wget carries no CA configuration for it.

Same image as the wait-for-postgresql container (global.postgresql.image,
visible from every subchart; busybox wget is in the alpine base), so a registry
mirror needs nothing extra. pgWaitTag is the fallback when values carry no tag;
scripts/bump-images.sh rewrites it with the in-cluster postgres tag. The image
runs as root by default, so the container sets its own non-root UID, except on
OpenShift, where restricted-v2 assigns one and rejects a fixed value. Bounded at
~5 minutes so an endpoint that never comes up fails with a readable message
instead of hanging the rollout.

  ctx   the subchart context
  name  the init container name
  url   the URL to probe
  what  what is being waited for, for the log lines

Usage:
  {{- include "neuraltrust-platform.http.waitInit" (dict "ctx" . "name" "wait-for-x" "url" "http://x.ns.svc.cluster.local/healthz" "what" "x") | nindent 6 }}
*/}}
{{- define "neuraltrust-platform.http.waitInit" -}}
{{- $ctx := .ctx -}}
{{- $url := .url | default "" | toString | trim -}}
{{- if hasPrefix "http://" $url -}}
{{- $pg := default dict (default dict $ctx.Values.global).postgresql -}}
{{- $img := default dict $pg.image -}}
{{- $pgWaitTag := "17.12-alpine" -}}
- name: {{ .name }}
  image: {{ include "neuraltrust-platform.image" (dict "repository" ($img.repository | default "europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/postgres") "tag" ($img.tag | default $pgWaitTag) "global" $ctx.Values.global) | quote }}
  imagePullPolicy: {{ $img.pullPolicy | default "IfNotPresent" }}
  command:
    - /bin/sh
    - -c
    - |
      URL={{ $url | quote }}
      WHAT={{ .what | default "the endpoint" | quote }}
      ATTEMPTS=60
      i=0
      until wget -q -T 2 -O /dev/null "$URL" 2>/dev/null; do
        i=$((i+1))
        if [ "$i" -ge "$ATTEMPTS" ]; then
          echo "${WHAT} at ${URL} still not answering after $((ATTEMPTS*5))s; giving up so the failure is visible rather than hanging." >&2
          exit 1
        fi
        echo "waiting for ${WHAT} at ${URL} (${i}/${ATTEMPTS})"
        sleep 5
      done
      echo "${WHAT} at ${URL} is answering"
  securityContext:
    allowPrivilegeEscalation: false
    readOnlyRootFilesystem: true
    runAsNonRoot: true
    {{- if not (include "neuraltrust-platform.isOpenshift" $ctx) }}
    runAsUser: 65534
    {{- end }}
    capabilities:
      drop: ["ALL"]
{{- end -}}
{{- end -}}

{{/*
Whether the in-cluster secrets generator issues the shared self-signed ingress
certificate (templates/ingress-tls-secret.yaml would otherwise render it).
*/}}
{{- define "neuraltrust-platform.ingress.tlsGenerated" -}}
{{- if and
  (eq (include "neuraltrust-platform.secretsGenerator.active" .ctx) "true")
  (eq (include "neuraltrust-platform.ingress.autoGenerateTLSSecret" (dict "global" .global)) "true")
  (eq (include "neuraltrust-platform.ingress.sharedTLSUsed" (dict "global" .global "ctx" .ctx)) "true") -}}true{{- end -}}
{{- end }}

{{/*
Whether an Ingress can reference the shared self-signed certificate at all.
Under gateway-api every component renders an HTTPRoute and TLS ends at the
operator's Gateway listener; with a cloud-managed certificate (ACM, GCP managed
certificates, Azure) renderTLS drops the tls block. Either way nothing reads the
certificate, so the chart does not issue one.
Args: dict "global" .Values.global
*/}}
{{- define "neuraltrust-platform.ingress.sharedTLSUsed" -}}
{{- if and
  (ne (include "neuraltrust-platform.ingress.gatewayApi" (dict "global" .global)) "true")
  (include "neuraltrust-platform.ingress.renderTLS" (dict "global" .global "ctx" .ctx "tlsEnabled" true)) -}}true{{- end -}}
{{- end }}
