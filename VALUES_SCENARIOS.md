# Values Files and Scenarios

Every file listed here exists in this repo. For a
guided first install see the [hybrid quick start](./README.md#quick-start-hybrid)
or [README-EXTERNAL.md](./README-EXTERNAL.md).

## How layering works

Most files here are **overlays**, not complete installs. Pick one base that
selects a topology and its products, then layer overlays on top:

```bash
helm upgrade --install neuraltrust-platform <chart> \
  -f <base>.yaml \
  -f <overlay>.yaml
```

Two rules cover almost every mistake:

- **Later `-f` wins.** When two files set the same key, the last one on the
  command line takes effect. Put the file whose opinion should survive last.
- **An overlay alone will not install.** Platform and product overlays set a few
  keys each. Without a base that selects `global.products`, the render fails
  with `hybrid requires at least one product`.

The `.yaml.example` suffix means "copy and edit" — none are applied as-is in
production. `values-required.yaml` and `values-openshift.yaml` carry no suffix
because they are usable directly.

## Core examples

The **Base?** column says whether a file installs on its own. A file marked "no"
renders an error until you layer it over one marked "yes".

| File | Mode | Base? | Purpose |
|---|---|:---:|---|
| [`values-required.yaml`](./values-required.yaml) | hybrid | yes | Hybrid preset (TrustGate and TrustGuard on) + enrolment / config-sync Secrets |
| [`values-hybrid.yaml.example`](./values-hybrid.yaml.example) | hybrid | yes | Hybrid topology with managed datastores |
| [`values-trustgate.yaml.example`](./values-trustgate.yaml.example) | hybrid | yes | Positive TrustGate + DataAgent slice |
| [`values-trustguard.yaml.example`](./values-trustguard.yaml.example) | hybrid | yes | Positive TrustGuard + DataAgent slice (NeuralTrust-hosted firewall) |
| [`values-red-teaming.yaml.example`](./values-red-teaming.yaml.example) | any | yes | Opt-in data-plane-api (TrustTest red teaming); off by default in every mode |
| [`values-hybrid-reference.yaml.example`](./values-hybrid-reference.yaml.example) | hybrid | no | Annotated reference for every hybrid knob — selects no products |
| [`values-external.yaml.example`](./values-external.yaml.example) | external | yes | Minimal self-hosted topology |
| [`values-managed-datastores.yaml.example`](./values-managed-datastores.yaml.example) | external | yes | Managed PostgreSQL, Redis, and ClickHouse |
| [`values-external-trustguard-only.yaml.example`](./values-external-trustguard-only.yaml.example) | external | no | Drops TrustGate — layer it over an external file |

The three positive slices combine in any order, so
`-f values-trustgate.yaml.example -f values-trustguard.yaml.example` is a valid
alternative to `values-required.yaml`.

## Platform overlays

Layer these over a core example.

| File | Applies to | Notes |
|---|---|---|
| [`values-openshift.yaml`](./values-openshift.yaml) | hybrid | Native OpenShift Routes. Sets `deploymentMode: hybrid`, so for external put it **before** the external file and re-assert `--set global.platform=openshift` |
| [`values-dataplane-gpu.yaml.example`](./values-dataplane-gpu.yaml.example) | both | GPU Firewall workers |
| [`values-firewall-decision.yaml.example`](./values-firewall-decision.yaml.example) | both | [NeuralTrust decision model](./docs/firewall-decision.md) on a dedicated GPU |
| [`values-gateway-api.yaml.example`](./values-gateway-api.yaml.example) | any | HTTPRoutes on an existing Gateway instead of Ingress |

For Kubernetes Ingress on OpenShift, set
`agentgateway.ingress.resourceType: ingress` — see
[README-OPENSHIFT.md](./README-OPENSHIFT.md).

AgentGateway dual discovery (exact host + header, or `*.llm` / `*.mcp` slug
with no header) is the chart default — no overlay is required. See
[docs/architecture.md](./docs/architecture.md).

## Observability overlays

| File | Purpose |
|---|---|
| [`values-observability-self-hosted.yaml.example`](./values-observability-self-hosted.yaml.example) | Umbrella OTel Collector and monitoring resources |

The umbrella OTel Collector is portable across hybrid and external. The
ClickStack OTel Collector is a product analytics component and only renders in
external mode.

## Scenario: default hybrid

```yaml
global:
  deploymentMode: "hybrid"
  platform: "kubernetes"
  domain: "platform.example.com"
  products:
    trustgate: true
    trustguard: true

agentgateway:
  configSync:
    existingSecret:
      name: "agentgateway-config-sync"
  dataagent:
    enrolment:
      existingSecret:
        name: "dataagent-enrolment-trustgate"

trustguard:
  configSync:
    existingSecret:
      name: "trustguard-config-sync"
  dataagent:
    enrolment:
      existingSecret:
        name: "dataagent-enrolment-trustguard"
  firewall:
    jwtExistingSecret:
      name: "trustguard-firewall"
```

Hybrid product OTLP is mandatory (enrolment-backed egress collector; no
`global.clickstack.enabled` / `egress.enabled` opt-out). Air-gapped or
local-only product telemetry requires `global.deploymentMode: external`.
Config-sync is on by default — overlays set `existingSecret` only (see
`values-hybrid.yaml.example`). Set `configSync.enabled: false` only for
Postgres-managed configuration.

## Scenario: self-hosted external

```yaml
global:
  deploymentMode: "external"
  superadmin:
    existingSecret:
      name: "onprem-superadmin"

trustguard:
  firewall:
    jwtExistingSecret:
      name: "trustguard-firewall"

alertengine:
  enabled: true
```

External mode renders ClickStack, DataCore, AlertEngine, the product API/app,
and the control and data planes. It does not render DataAgent. Bootstrap
admin: prefer `global.superadmin.existingSecret.name` pointing at a
pre-created Secret; inline `email` + `password` still works but enters Helm
release history.

## Scenario: managed datastores

```yaml
global:
  deploymentMode: "external"
  postgresql:
    deploy: false
  redis:
    deploy: false
  clickhouse:
    host: "clickhouse.example.com"
    httpPort: "8443"
    nativePort: "9440"

infrastructure:
  clickhouse:
    deploy: false

trustguard:
  firewall:
    jwtExistingSecret:
      name: "trustguard-firewall"
```

Use existing secrets and generic service endpoints as shown in
`values-managed-datastores.yaml.example`. Pre-create the PostgreSQL role
and database, or opt in to `global.postgresql.managedBootstrap`. In external
mode, runtime services inherit the `global.postgresql` / `global.redis` endpoint
when their own `*.database` / `*.redis` fields are empty.

## Scenario: OpenShift

`values-openshift.yaml` selects Routes and the OpenShift platform only, so layer
it over a file that selects products:

```bash
helm upgrade --install neuraltrust-platform <chart> \
  --namespace neuraltrust --create-namespace \
  -f values-required.yaml \
  -f values-openshift.yaml \
  --set global.domain=apps.example.com
```

When an Ingress controller and certificate Secret are managed separately, add
`agentgateway.ingress.resourceType: ingress` to keep Kubernetes Ingress instead
of Routes.

## Scenario: GPU Firewall

Layer `values-dataplane-gpu.yaml.example` over `values-required.yaml`. Replace
the generic image registry and scheduling labels with values for the GPU pool.
The example sets `global.firewall.deploy: true`, because every mode otherwise
uses the NeuralTrust-hosted firewall. The gateway remains CPU-only; workers request
GPUs.

## Scenario: NeuralTrust-hosted Firewall

The default in every mode. TrustGuard calls the firewall NeuralTrust hosts, so
no firewall models run in your cluster. It authenticates with its own
`FIREWALL_JWT`: a per-install client that carries the firewall URL.

- **Hybrid:** app.neuraltrust.ai shows it once, next to the other tokens, when
  it creates a private TrustGuard.
- **External and saas:** ask NeuralTrust for this install's firewall key before
  installing; NeuralTrust sends it to you over a secure channel.

Store it in a Secret in the release namespace (key `FIREWALL_JWT`), then:

```yaml
trustguard:
  firewall:
    jwtExistingSecret:
      name: "trustguard-firewall"
```

`trustguard.firewall.jwt: "<token>"` stores it inline instead, which needs chart
Secret generation. TrustGate's smart-routing complexity scoring takes its own
token the same way, under `agentgateway.firewall`; it is optional.

An install with TrustGuard and neither a token nor
`global.firewall.deploy: true` fails the render, naming both options.

The EU endpoint is `https://firewall.neuraltrust.ai`, the US one
`https://firewall.us.neuraltrust.ai`; the token names the one that issued it.
`trustguard.firewall.baseURL` overrides it, for example to reach the same
hostname over Private Service Connect with a different DNS name.

Allow outbound TCP 443 to that hostname
([docs/hybrid-network.md](./docs/hybrid-network.md)), or reach it privately:

- **Over the internet**, the hostname is served through NeuralTrust's edge,
  protected by Cloudflare. Nothing else to configure.
- **Over Google Cloud Private Service Connect**, create a PSC endpoint to the
  service attachment NeuralTrust shares with you. Then add a private DNS zone in
  your VPC for that one hostname (for example `firewall.neuraltrust.ai.`), with
  an `A` record pointing at the endpoint IP. The URL in the token stays as it
  is: TLS and routing depend on the hostname, so it never changes between
  internet and PSC. Create a zone for the hostname only, never for the parent
  domain, or other NeuralTrust names stop resolving inside your VPC.

## Scenario: in-cluster Firewall

To keep running the firewall models in your own cluster, as every mode did
before the hosted firewall became the default:

```yaml
global:
  firewall:
    deploy: true
```

The render is then the same as before, and `trustguard.firewall.jwt` is
ignored. Size the firewall workers with [docs/sizing.md](./docs/sizing.md).

## Scenario: external Firewall

When a firewall already runs in the cluster (for example one GPU-backed firewall
shared by several releases), keep TrustGuard but leave the firewall subchart out:

```yaml
global:
  firewall:
    deploy: false
    baseURL: "http://firewall.<namespace>.svc.cluster.local"
    existingSecret:
      name: "<secret holding that firewall's JWT_SECRET>"
      key: "JWT_SECRET"
```

TrustGuard and TrustGate complexity scoring call `baseURL` and sign with that
key, and `trustguard.firewall.jwt` is ignored. No firewall gateway, workers,
`firewall-config` or `firewall-secrets` render. The Secret lives in the release
namespace and must carry the same `JWT_SECRET` the external firewall verifies
with; see [SECRETS.md](./SECRETS.md#firewall).

## Scenario: no telemetry egress

Use external mode. The ClickStack collector writes product telemetry to the
selected ClickHouse instance, and neither it nor the umbrella collector exports
to NeuralTrust. Layer `values-observability-self-hosted.yaml.example` to add the
umbrella collector and Prometheus Operator resources when CRDs are available.

## Scenario: TrustGate secret stores

Credential fields in TrustGate (LLM API keys, MCP upstream tokens, OAuth client
secrets) can hold a reference such as `secret://corp-vault/ai/openai#api_key`
instead of the value. The planes this release runs read the value from your
store; it never reaches NeuralTrust. Declare the stores under
`agentgateway.secretStores.stores`. Needs an agentgateway image v0.88.0 or later.

```yaml
agentgateway:
  serviceAccount:
    annotations:
      eks.amazonaws.com/role-arn: arn:aws:iam::123456789012:role/trustgate-secrets
  secretStores:
    stores:
      - name: corp-vault
        type: hashicorp_vault
        allowedPaths: ["ai/"]
        allowedDestinations: ["api.openai.com", "*.openai.azure.com"]
        hashicorpVault:
          address: https://vault.corp.example:8200
          mount: secret
          kvVersion: 2
          caCertSecret: {name: vault-ca}
          auth: {method: kubernetes, role: trustgate}
      - name: aws
        type: aws_secrets_manager
        allowedPaths: ["prod/ai/"]
        awsSecretsManager: {region: eu-west-1}
```

| Mode | Workloads that load the store file | `SECRET_STORES_GATEWAYS` default |
|---|---|---|
| `hybrid` | proxy, mcp | `hybrid` |
| `external` | admin, proxy, mcp | `all` |
| `saas` (customer central control plane) | admin, proxy, mcp | `all` |
| `dedicated` | refused at render | — |

- The plane authenticates to the store with its own identity: workload identity
  through `agentgateway.serviceAccount.annotations`, the pod's ServiceAccount
  token for Vault Kubernetes auth, or a Kubernetes Secret named by a `*Secret`
  field (`caCertSecret`, `secretIdSecret`, `tokenSecret`, `apiKeySecret`,
  `jwtSecret`, `file.existingSecret`). The chart mounts those read-only under
  `/etc/trustgate/secret-store-credentials/<store>/` and writes the matching
  `*_file` paths into the store file. A credential written inline fails the
  render.
- `allowedPaths` is required: references outside those prefixes are refused.
  `allowedDestinations` limits the upstream hosts a resolved value may be sent
  to.
- The chart writes the stores with keys in snake_case and leaves validation to
  TrustGate, which reads the file strictly. A pod refuses to start on an invalid
  store file, so a bad upgrade stalls the rollout while the old pods keep
  serving.
- The store file is a ConfigMap mounted as a directory. TrustGate reloads it on
  change, so editing stores does not roll the pods. A running pod that finds the
  edited file invalid keeps its previous stores and reports the error in the
  console's store health, and its next restart fails. **Check store health after
  editing stores.**
- Remote data planes of a `saas` install resolve with the stores in their own
  hybrid release, not the central one.
- **Optional check on `external` or `saas`:** from agentgateway v0.88, a stored
  credential that is a whole `secret://…` string is treated as a reference,
  whether or not stores are configured.
  `kubectl exec deploy/agentgateway-admin -- trustgate secret-refs-scan` lists
  such values (exit code 3) so you can replace them. Hybrid installs have nothing
  to scan locally: their credentials live in NeuralTrust's control plane.
- **Rollback:** a chart rolled back below this version stops resolving
  references. Replace them with values before rolling back.

---

<sup>**Looking for v1?** The legacy TrustGate/Kafka line ended at [v1.14.16](https://github.com/NeuralTrust/neuraltrust-platform/releases?page=3#release-v1.14.16) — install it with `--version ~1.14.0`.</sup>
