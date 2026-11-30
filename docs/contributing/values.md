# Values

`values.yaml` is the contract. Keep the common path small and leave unusual
cases as opt-in escapes.

## Choosing an approach

When several designs work, prefer the one that keeps overlays smallest:

1. **Fix the default** in the chart or the service when the need is universal.
2. **One global knob** (`global.ingress.*`, `global.imageRegistry`, shared
   secrets) over the same setting copied per service.
3. **An opt-in flag** whose default is off or empty.
4. **A per-service override** only for a genuine exception.
5. **A comment** for prerequisites Helm cannot express (DNS, certificates,
   cloud IAM). Do not invent values to document them.

If most operators would need a key in their overlay, the default is wrong.

## Adding a value

1. Add it to `values.yaml` with a safe default and a short comment.
2. Add it to `values-required.yaml` only when every operator must decide it.
3. Touch `values-openshift.yaml` only when OpenShift behaves differently.
4. Update the generic example that exercises it.

Document escape hatches in the comment on the default, not by adding them to
every example.

## Structure

- `global.*`: topology, products, ingress, registry, datastores, secrets and
  cross-cutting settings
- `infrastructure.*`: in-cluster versus managed datastores
- one root per subchart, named after it with no prefix: `agentgateway`,
  `trustguard`, `dataagent`, `datacore`, `databridge`, `alertengine`,
  `clickstack-otel-collector`, `clickstack-ingest-gateway`, `control-plane-api`,
  `control-plane-app`, `data-plane-api`, `clickhouse`, `firewall`, `watchdog`

## Examples and overlays

- `values-*.yaml.example` files use only generic domains, endpoints, Secret names,
  cloud identifiers and `<placeholder>` values.
- An overlay carries only intentional changes. Do not restate defaults,
  including `""`, `[]` and `false`, and do not copy whole service blocks.
- Never put a credential, or a sample shaped like one, in a tracked values file.
  Prefer `existingSecret` and key references.
- `global.imageRegistry` is the single registry mirror. Per-component
  `image.repository` is only for images whose paths really differ.
