{{- define "dataagent.egressConfigmapData" -}}
{{- $egressCfg := default dict (default dict (default dict .Values.global).clickstack).egress -}}
{{- /* Metrics leave for NeuralTrust only with the operator's consent
       (global.observability.operationalTelemetry), and then only the support
       telemetry allowlist below. Traces never leave. Product logs are the
       mandatory hybrid contract and pass unchanged. */ -}}
{{- $supportMetrics := eq (include "neuraltrust-platform.operationalTelemetry.enabled" .) "true" -}}
extensions:
  health_check:
    # Default global.clickstack.egress.listenHost "::" → [::]:port (dual-stack
    # on Linux). 0.0.0.0 is IPv4-only and breaks probes/Service on IpFamily=ipv6.
    endpoint: {{ include "neuraltrust-platform.clickstackEgress.listenEndpoint" (dict "ctx" . "port" 13133) | quote }}
  oauth2client:
    client_id: {{ include "neuraltrust-platform.clickstackEgress.clientId" . | quote }}
    client_secret: {{ include "neuraltrust-platform.clickstackEgress.clientSecret" . | quote }}
    token_url: {{ include "neuraltrust-platform.clickstackEgress.tokenURL" . | quote }}
    scopes: ["otlp:write"]
    timeout: 10s
    {{- /* Refresh this far ahead of expiry. The token TTL reads like an hour of
           cover but is not: at 2m the agent refreshed ~58min in, and a broker
           outage spanning that moment failed the mint outright. 10m absorbs a
           short outage using the token's own remaining validity, before the
           queue below has to do anything (AUT-510). */}}
    expiry_buffer: 10m
  {{- /* Disk-backed queue for the exporter. Without it there is no buffer at all:
         a batch in flight when the broker goes away is retried in memory and then
         dropped, and anything held is lost if the collector restarts.

         The directory must be a mounted volume — this container runs
         readOnlyRootFilesystem: true. The chart mounts an emptyDir, so the queue
         survives a collector restart and the outage itself but NOT pod
         rescheduling. That is deliberate: a PersistentVolume here would put a
         storage requirement on every hybrid data plane, including air-gapped and
         edge installs with no dynamic provisioner. */}}
  file_storage/queue:
    directory: /var/lib/otelcol/queue
    {{- /* Last resort, per file (logs and metrics have one each): 2 x 480 MiB
           stays under the volume's 1Gi sizeLimit, past which the pod is evicted
           with its queue. A queue that reaches max_size can no longer delete
           what it sent and loses most of it, so queue_size must fill first. */}}
    max_size: 503316480

receivers:
  otlp:
    protocols:
      grpc:
        endpoint: {{ include "neuraltrust-platform.clickstackEgress.listenEndpoint" (dict "ctx" . "port" 4317) | quote }}
      http:
        endpoint: {{ include "neuraltrust-platform.clickstackEgress.listenEndpoint" (dict "ctx" . "port" 4318) | quote }}

processors:
  memory_limiter:
    check_interval: 1s
    limit_percentage: 65
    spike_limit_percentage: 20
  batch:
    send_batch_size: 200
    send_batch_max_size: 200
    timeout: 1s
  {{- if $supportMetrics }}
  # Support telemetry allowlist: these metric names from these services, these
  # datapoint attribute keys with values of a fixed shape, these resource
  # attribute keys. Everything else is dropped here, before it leaves the
  # cluster. A metric matching any condition below is dropped.
  filter/support_metrics:
    error_mode: ignore
    metrics:
      metric:
        - 'not IsMatch(metric.name, "{{ include "neuraltrust-platform.supportTelemetry.metricNamesRegex" . }}")'
        - 'metric.name != "watchdog.up" and not IsMatch(resource.attributes["service.name"], "{{ include "neuraltrust-platform.supportTelemetry.servicesRegex" . }}")'
        - 'metric.name == "watchdog.up" and resource.attributes["service.name"] != "{{ include "neuraltrust-platform.supportTelemetry.senderServiceName" . }}"'
  transform/support_metrics:
    error_mode: ignore
    metric_statements:
      - context: datapoint
        statements:
          - 'keep_matching_keys(datapoint.attributes, "{{ include "neuraltrust-platform.supportTelemetry.pointAttributesRegex" . }}")'
          {{- /* Only a string or an int (status_code is an int) can pass.
                 IsMatch would read any other type as a string, bytes as hex,
                 which can fit a shape, so every other type becomes "other". */}}
          {{- range $key, $shape := include "neuraltrust-platform.supportTelemetry.pointAttributeShapes" . | fromYaml }}
          {{- $v := printf "datapoint.attributes[%q]" $key }}
          - 'set({{ $v }}, "other") where {{ $v }} != nil and (not (IsString({{ $v }}) or IsInt({{ $v }})) or not IsMatch({{ $v }}, "{{ $shape }}"))'
          {{- end }}
      - context: scope
        statements:
          - 'delete_matching_keys(scope.attributes, ".*")'
      - context: resource
        statements:
          {{- /* SHA256 errors on a non-string, and error_mode: ignore would
                 then let the raw value through, so drop those first. */}}
          - 'delete_key(resource.attributes, "service.instance.id") where resource.attributes["service.instance.id"] != nil and not IsString(resource.attributes["service.instance.id"])'
          - 'set(resource.attributes["service.instance.id"], SHA256(resource.attributes["service.instance.id"])) where resource.attributes["service.instance.id"] != nil'
          - 'set(resource.attributes["nt.deployment_mode"], "{{ .Values.global.deploymentMode | default "hybrid" }}")'
          - 'set(resource.attributes["nt.support_sender"], "clickstack-egress-collector")'
          - 'keep_matching_keys(resource.attributes, "{{ include "neuraltrust-platform.supportTelemetry.resourceAttributesRegex" . }}")'
          - 'delete_key(resource.attributes, "service.version") where resource.attributes["service.version"] != nil and (not IsString(resource.attributes["service.version"]) or not IsMatch(resource.attributes["service.version"], "{{ include "neuraltrust-platform.supportTelemetry.versionRegex" . }}"))'
  {{- end }}

exporters:
  # Accepts what must not leave (operational traces, and metrics without
  # consent), so senders never see export errors.
  nop: {}
  otlphttp/saas:
    endpoint: {{ include "neuraltrust-platform.clickstackEgress.saasEndpoint" . | quote }}
    auth:
      authenticator: oauth2client
    compression: gzip
    {{- $egressCa := include "neuraltrust-platform.clickstackEgress.tlsCaSecretName" . -}}
    {{- if $egressCa }}
    tls:
      ca_file: /etc/otelcol/ca/ca.crt
      {{- /* ca_file alone replaces system roots (otelcol default). Keep them
             so a chart CA for DataBridge/config-sync does not break a
             publicly-terminated telemetry hop. */}}
      {{- if eq (include "neuraltrust-platform.clickstackEgress.includeSystemCaCerts" .) "true" }}
      include_system_ca_certs_pool: true
      {{- end }}
    {{- end }}
    sending_queue:
      enabled: true
      storage: file_storage/queue
      {{- /* Bytes, not batches. A batch closes every second while there is
             traffic, whatever its size, so a limit of 1000 batches was full
             in under 20 minutes with the volume almost empty. 240 MiB per
             signal, because small batches take up to twice their size on
             disk and the file has to stay under max_size. */}}
      sizer: bytes
      queue_size: 251658240
    retry_on_failure:
      enabled: true
      initial_interval: 5s
      max_interval: 30s
      {{- /* An outage of up to a day loses nothing that fits the queue. A
             batch the endpoint refuses for good (a 4xx) is dropped at once
             and does not wait for this. */}}
      max_elapsed_time: 86400s

service:
  extensions: [health_check, oauth2client, file_storage/queue]
  pipelines:
    logs:
      receivers: [otlp]
      processors: [memory_limiter, batch]
      exporters: [otlphttp/saas]
    traces:
      receivers: [otlp]
      processors: [memory_limiter]
      exporters: [nop]
    metrics:
      receivers: [otlp]
      {{- if $supportMetrics }}
      processors: [memory_limiter, filter/support_metrics, transform/support_metrics, batch]
      exporters: [otlphttp/saas]
      {{- else }}
      processors: [memory_limiter]
      exporters: [nop]
      {{- end }}
  telemetry:
    logs:
      level: info
{{- end }}

{{- define "dataagent.egressConfigmap" -}}
{{- if .Values.egressPrimary }}
apiVersion: v1
kind: ConfigMap
metadata:
  name: {{ include "neuraltrust-platform.clickstackEgress.fullname" . }}-config
  namespace: {{ .Release.Namespace }}
  labels:
    {{- include "dataagent.labels" . | nindent 4 }}
    app.kubernetes.io/component: clickstack-egress-collector
data:
  config.yaml: |
    {{- include "dataagent.egressConfigmapData" . | nindent 4 }}
{{- end }}
{{- end }}
