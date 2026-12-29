{{/*
The public hosts of this release, for the DNS records NOTES.txt prints.

Reads the manifests the release renders (Ingress, OpenShift Route, HTTPRoute and
the LoadBalancer Services remote data planes dial) instead of repeating their
conditions, so a host is listed exactly when something in the release serves it.
A component that starts exposing a host from another file needs a row in
$sources.

Args: the root context of NOTES.txt (reads .Template.BasePath and .Subcharts).
Returns YAML: records, a list of {host, kind, name} in render order. An object
with no host an operator can create yields one record with an empty host.
*/}}
{{- define "neuraltrust-platform.publicHosts" -}}
{{- $root := . -}}
{{- $sources := list
      (dict "chart" "agentgateway" "files" (list "ingress.yaml" "routes.yaml" "httproute.yaml" "configsync-public-service.yaml"))
      (dict "chart" "trustguard" "files" (list "ingress.yaml" "httproute.yaml" "configsync-public-service.yaml"))
      (dict "chart" "control-plane-app" "files" (list "app/service.yaml"))
      (dict "chart" "control-plane-api" "files" (list "api/service.yaml"))
      (dict "chart" "data-plane-api" "files" (list "api/service.yaml"))
      (dict "chart" "datacore" "files" (list "ingress.yaml" "httproute.yaml"))
      (dict "chart" "clickstack-ingest-gateway" "files" (list "ingress.yaml" "httproute.yaml"))
      (dict "chart" "databridge" "files" (list "service-southbound.yaml")) -}}
{{- $chartPath := trimSuffix "/templates" .Template.BasePath -}}
{{- $records := list -}}
{{- range $source := $sources -}}
{{- if hasKey $root.Subcharts $source.chart -}}
{{- $ctx := index $root.Subcharts $source.chart -}}
{{- range $file := $source.files -}}
{{- range $doc := regexSplit "(?m)^---[ \t]*$" (include (printf "%s/charts/%s/templates/%s" $chartPath $source.chart $file) $ctx) -1 -}}
{{- $object := fromYaml $doc -}}
{{- $kind := $object.kind | default "" -}}
{{- $hosts := list -}}
{{- if eq $kind "Ingress" -}}
  {{- range $rule := $object.spec.rules -}}{{- $hosts = append $hosts ($rule.host | default "") -}}{{- end -}}
{{- else if eq $kind "HTTPRoute" -}}
  {{- $hosts = $object.spec.hostnames | default (list "") -}}
{{- else if eq $kind "Route" -}}
  {{- $wildcard := eq ($object.spec.wildcardPolicy | default "") "Subdomain" -}}
  {{- $hosts = list (printf "%s%s" (ternary "*." "" $wildcard) ($object.spec.host | default "")) -}}
{{- else if and (eq $kind "Service") (eq ($object.spec.type | default "") "LoadBalancer") -}}
  {{- if eq $source.chart "databridge" -}}
    {{- $hosts = list (include "neuraltrust-platform.saas.databridgeHost" $root) -}}
  {{- else -}}
    {{- with dig "metadata" "annotations" "neuraltrust.ai/config-sync-host" "" $object -}}{{- $hosts = list . -}}{{- end -}}
  {{- end -}}
{{- end -}}
{{- /* Without global.domain a host has no suffix ("*.llm.") or is a single label
       ("control-plane-app"). Neither is a name anyone can create, so an object
       with only such hosts counts as one without a host. */ -}}
{{- $usable := list -}}
{{- range $host := $hosts | uniq -}}
  {{- if or (not $host) (and (contains "." $host) (not (hasSuffix "." $host))) -}}{{- $usable = append $usable $host -}}{{- end -}}
{{- end -}}
{{- if and $hosts (not $usable) -}}{{- $usable = list "" -}}{{- end -}}
{{- range $host := $usable -}}
  {{- $records = append $records (dict "host" $host "kind" $kind "name" $object.metadata.name) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- dict "records" $records | toYaml -}}
{{- end }}

{{/*
What to do after the install, computed from the values: the DNS records to
create, one readiness command per enabled product, and where to look when
something is not ready.

Args: the root context of NOTES.txt.
*/}}
{{- define "neuraltrust-platform.nextSteps" -}}
{{- $ns := .Release.Namespace -}}
{{- $external := eq (include "neuraltrust-platform.isExternal" .) "true" -}}
{{- $named := list -}}
{{- $unnamed := list -}}
{{- $defaulted := list -}}
{{- $kinds := dict -}}
{{- range $record := (include "neuraltrust-platform.publicHosts" . | fromYaml).records -}}
  {{- $_ := set $kinds $record.kind true -}}
  {{- $object := printf "%s/%s" $record.kind $record.name -}}
  {{- /* global.domain defaults to neuraltrust.ai, where an operator cannot create
         a record: a host under it means the domain was never set. */ -}}
  {{- if hasSuffix ".neuraltrust.ai" $record.host -}}{{- $defaulted = append $defaulted $object -}}
  {{- else if $record.host -}}{{- $named = append $named $record -}}
  {{- else -}}{{- $unnamed = append $unnamed $object -}}{{- end -}}
{{- end -}}

{{- /* Deployment names come from the subchart values where they can be changed. */ -}}
{{- $products := list -}}
{{- if eq (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustgate")) "true" -}}
  {{- $ag := .Values.agentgateway -}}
  {{- $names := list $ag.dataPlane.name -}}
  {{- if $ag.mcp.enabled -}}{{- $names = append $names $ag.mcp.name -}}{{- end -}}
  {{- if $external -}}{{- $names = append $names $ag.controlPlane.name -}}{{- end -}}
  {{- $products = append $products (dict "label" "TrustGate" "names" $names) -}}
{{- end -}}
{{- if eq (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "trustguard")) "true" -}}
  {{- $names := list .Values.trustguard.dataPlane.name -}}
  {{- if $external -}}{{- $names = append $names .Values.trustguard.controlPlane.name -}}{{- end -}}
  {{- $products = append $products (dict "label" "TrustGuard" "names" $names) -}}
{{- end -}}
{{- if eq (include "neuraltrust-platform.product.enabled" (dict "ctx" . "product" "dataPlane")) "true" -}}
  {{- $products = append $products (dict "label" "Data plane API" "names" (list "data-plane-api")) -}}
{{- end -}}
{{- if $external -}}
  {{- $products = append $products (dict "label" "Console" "names" (list "control-plane-app" "control-plane-api")) -}}
{{- end -}}

{{- $step := 1 -}}
Next steps:
{{- if $defaulted }}
  {{ $step }}. Set global.domain to a domain you own, or a host on each component, and upgrade.
     These still use the default, neuraltrust.ai, where you cannot create DNS records: {{ join ", " ($defaulted | uniq) }}.
{{- $step = add $step 1 }}
{{- end }}
{{- if $named }}
  {{ $step }}. Create these DNS records. Each one points at the address of the object beside it.
{{- $step = add $step 1 }}
{{- range $named }}
     {{ printf "%-50s" .host }} {{ .kind }}/{{ .name }}
{{- end }}
{{- if hasKey $kinds "HTTPRoute" }}
     An HTTPRoute uses the address of its Gateway.
{{- end }}
{{- if hasKey $kinds "Route" }}
     A Route uses the address of the OpenShift router.
{{- end }}
     To see the addresses:
{{- if hasKey $kinds "HTTPRoute" }}
{{- range $parent := .Values.global.ingress.gatewayApi.parentRefs }}
       kubectl get gateway {{ $parent.name }} -n {{ $parent.namespace | default $ns }}
{{- end }}
{{- end }}
{{- if hasKey $kinds "Ingress" }}
       kubectl get ingress -n {{ $ns }}
{{- end }}
{{- if hasKey $kinds "Service" }}
       kubectl get svc -n {{ $ns }}
{{- end }}
{{- if hasKey $kinds "Route" }}
       kubectl get routes.route.openshift.io -n {{ $ns }}
{{- end }}
{{- if include "neuraltrust-platform.isOpenshift" . }}
     Hosts under the cluster's own apps domain need no record: the router's wildcard DNS covers them.
{{- end }}
{{- end }}
{{- if $unnamed }}
  {{ $step }}. Give these a host name. They have none, or one without a domain: {{ join ", " $unnamed }}.
     Set global.domain, or a host on each component, and upgrade.
{{- $step = add $step 1 }}
{{- end }}
{{- if $products }}
  {{ $step }}. Check that each product is ready:
{{- $step = add $step 1 }}
{{- range $products }}
     {{ printf "%-15s" (printf "%s:" .label) }} kubectl wait --for=condition=Available --timeout=10m -n {{ $ns }}{{ range .names }} deployment/{{ . }}{{ end }}
{{- end }}
{{- end }}
  {{ $step }}. If something is not ready, `ntctl doctor --namespace {{ $ns }} --release {{ .Release.Name }}` says why. It works on installs made with Helm.
     Troubleshooting: https://docs.neuraltrust.ai/neuraltrust/deployment/troubleshooting
     Before going live: https://docs.neuraltrust.ai/neuraltrust/deployment/validation
{{- end }}
