# Templates

## Helpers

Shared logic lives in `templates/_helpers.tpl`, and per-subchart logic in
`charts/<name>/templates/_helpers.tpl`. Parent-chart helpers are named
`neuraltrust-platform.<name>`, and each one has a comment stating its inputs and
precedence.

## Guards

- Wrap optional resources in their flag or the `condition` from `Chart.yaml`.
- Use `default` and `hasKey`: minimal overlays leave most values absent.
- Branch on topology with `isHybrid`, `isExternal`, `isSaas` and `isDedicated`,
  and on products with `product.enabled`. A hybrid-only resource must also
  check `isDedicated`.
- Branch on OpenShift with `isOpenshift` and on the ingress provider with
  `ingress.provider`.

## Names and labels

- Use `neuraltrust-platform.labels` and `neuraltrust-platform.selectorLabels`.
- Resource names are fixed and carry no release-name prefix. A subchart sets
  `fullnameOverride` in its own `values.yaml`; `app.kubernetes.io/*` labels keep
  the chart and component names.

## Images

Every subchart has an image helper (`<chart>.image`) that applies
`global.imageRegistry`. Render images through it, never by joining
`repository:tag` by hand:

```gotemplate
image: {{ include "trustguard.image" (dict "repository" $repo "tag" $tag "global" .Values.global) | quote }}
```

A repository that already starts with the registry is used as it is.

## Image pull secrets

The default pull secret is `gcr-secret`. Leave `imagePullSecrets` unset in a
subchart's `values.yaml` and render it through
`neuraltrust-platform.subchart.imagePullSecrets`, which resolves the local key,
then `global.imagePullSecrets`, then `gcr-secret`. Never pin `gcr-secret` in
values: a pin outranks the global list. `"none"` suppresses it.

Pods that a service creates at runtime must get the same secret: the chart
passes the resolved name in an environment variable, as `data-plane-api` does
with `K8S_JOB_IMAGE_PULL_SECRET`.

## Ingress

Use the `neuraltrust-platform.ingress.*` helpers for annotations, class, host
and TLS, and `service.negAnnotations` for NEGs. Resolve the host once
(`ingress.host`: explicit host, then `<hostPrefix>.<global.domain>`) and reuse
it for both `tls.hosts` and `rules.host`. OpenShift Routes keep their own
`<service-name>.<domain>` naming and do not call `ingress.host`.

## Proxy

Add `{{- include "neuraltrust-platform.proxy-env" . | nindent N }}` to every
container that makes outbound HTTP calls.

## GitOps renders

Argo CD and Flux render with `helm template`, which cannot `lookup`. A hybrid
render must depend on values alone, or the live object never matches
(`scripts/helm-render-tests/38-hybrid-render-is-lookup-free.sh`). When a lookup
is the only way to keep a live immutable field, add a value that gives the same
render without it, as `global.inheritStorageClass` does.
