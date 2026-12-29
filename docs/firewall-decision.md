# Firewall decision models

Firewall v3.1.1 supports the NeuralTrust decision model in your cluster and
six hosted decision providers. Both options require the TrustGuard product
and `global.firewall.deploy: true`. They affect only the Firewall installed
by this release. The worker and gateway decision settings are off by default.

**Upgrading from v2** — Replace `azure_foundry`, `vertex`, `gemini`,
`openai_chat` or `anthropic` before upgrading. The gateway no longer accepts
general LLM providers, even for direct decision requests. Remove `project`,
`location` and `entraScope` and any corresponding environment overrides.
On Azure, `microsoft` is not a new name for `azure_foundry`: it calls a
decision model deployment at its own endpoint, not a general LLM. The
`/v1/decision/checks` route is also gone; use `/v1/decision` or `doubleCheck`.
Review the model, endpoint and credentials for the new provider. Keep all
Firewall images on the same release.

## Run the NeuralTrust model in your cluster

Layer [values-firewall-decision.yaml.example](../values-firewall-decision.yaml.example)
over your install values. It enables the following settings.

```yaml
global:
  products:
    trustguard: true
  firewall:
    deploy: true
firewall:
  firewall:
    workers:
      decision-model:
        enabled: true
    gateway:
      decision:
        enabled: true
        provider: neuraltrust
        doubleCheck: true
```

The chart creates the `decision-model-worker` Deployment and ClusterIP Service.
The gateway uses `nt-decision-1` and reads `DECISION_MODEL_WORKER_URL` from
`firewall-config` (`http://decision-model-worker:80`). It signs short-lived
tokens with the existing Firewall `JWT_SECRET`. Leave `url` and
`apiKeyExistingSecret.name` empty and remove any worker URL override.

- Reserve one **exclusive NVIDIA L4** per replica or an equivalent GPU with
  FP8 support (compute capability 8.9 or newer) on a Linux amd64 node.
  The NVIDIA device plugin must advertise `nvidia.com/gpu`. If you also use
  shared GPUs, set `firewall.firewall.workers.decision-model.nodeSelector`
  and any required `tolerations` to target the exclusive pool. The other
  workers can stay on CPU.
- The default replica requests 1 CPU and 4 GiB of RAM, with limits of 3 CPUs
  and 8 GiB. The dedicated `firewall-decision-model` image includes the
  Nemotron 3.5 Decision 8B weights. It follows `workerDefaults.image.tag`
  and `global.imageRegistry`. Mirror this image too if you use a private registry.
- To stage a rollout, enable just the worker first. Wait for
  `kubectl rollout status deployment/decision-model-worker -n neuraltrust`
  before selecting `provider: neuraltrust` and enabling gateway decisions.
  The default `Recreate` strategy releases the GPU before replacement, so
  the worker is unavailable during upgrades. Switch providers or disable
  decisions before removing the worker.
- Configure resources, scheduling and runtime overrides under
  `firewall.firewall.workers.decision-model`. Its `extraEnv` entries override
  individual `defaultEnv` settings without changing other workers.
  See [worker defaults](../charts/firewall/values.yaml).

## Choose when to call the model

`gateway.decision.enabled: true` configures `POST /v1/decision` and
`GET /v1/decision/health`. Leave `doubleCheck: false` for direct requests only.
Set it to `true` for a second opinion on detector results.

**With a hosted provider, reviewed content leaves the cluster.** Toxicity
and topic guard send only flagged results. Jailbreak, indirect prompt
injection and multi-turn guard can also send unflagged inputs near their
decision thresholds. Jailbreak can additionally escalate obfuscated text.
The decision model can clear flags or flag previously allowed inputs.
Reviewed results include `double_check` metadata.

A failed call or timeout fails the detector request. Keep
`doubleCheckTimeoutSeconds` below the caller's timeout (30 seconds for
TrustGuard). The budget covers all reviewed texts and retries in the request.

## Use a hosted decision model

Leave the GPU worker disabled. Allow gateway egress to the provider and create
an API-key Secret in the release namespace. This example reads the key from a file.

```bash
kubectl create secret generic firewall-decision -n neuraltrust \
  --from-file=DECISION_SERVICE_API_KEY=/path/to/provider-api-key
```

This example selects Liquid D1 in your in-cluster Firewall values.

```yaml
firewall:
  firewall:
    gateway:
      decision:
        enabled: true
        provider: liquid
        model: d1
        apiKeyExistingSecret:
          name: firewall-decision
```

| Provider | Default model | Other options |
| --- | --- | --- |
| `typesafe` | `jev-latest` | API key |
| `liquid` | `d1` | Also accepts `d1-ultra` |
| `cloudflare` | `clef` | Also accepts `clef-flash`. Set `cloudflareAccountId` unless you supply `url`. |
| `openai` | `gpt-6-luna` | OpenAI Decisions API |
| `microsoft` | `Decision-1` | Set `model` to your deployment name and `url` to your full System One endpoint. Supports Entra ID. |
| `google` | `gemini-decision-2` | Also accepts `gemini-decision-1` |

### Microsoft Entra ID

Set `auth: entra` and omit the API-key Secret. The gateway uses
`DefaultAzureCredential`. Firewall v3.1.1 defaults to the token scope
`https://cognitiveservices.azure.com/.default`. Leave `microsoftEntraScope`
empty to use the image default. To keep the previous scope, uncomment the
`microsoftEntraScope` line below.

The gateway can reuse `global.azureIdentity` for a managed identity or a service
principal. For AKS workload identity, configure the federated credential for
the release namespace and Firewall ServiceAccount and grant the identity
the Foundry User role.

```yaml
global:
  azureIdentity:
    method: workload-identity
    clientId: your-managed-identity-client-id
    applyGlobally: true
firewall:
  firewall:
    gateway:
      decision:
        enabled: true
        provider: microsoft
        auth: entra
        # microsoftEntraScope: https://ai.azure.com/.default
        url: https://your-resource.services.ai.azure.com/providers/microsoft/v1/systemone
        model: Decision-1
```

To scope the identity to the Firewall, use
`firewall.firewall.serviceAccount.annotations` instead of `applyGlobally`.
To use a pre-created ServiceAccount on the gateway, set `serviceAccount.create: false`
and `serviceAccount.name` to that account.

## Reach a provider through a private endpoint

Some clusters cannot resolve the provider's hostname to its private endpoint,
for example an on-premises cluster calling a Microsoft System One resource
whose public endpoint is restricted. Set `hostAliases` on the gateway to add
the private IP to the pod's `/etc/hosts` without changing cluster DNS.

```yaml
firewall:
  firewall:
    gateway:
      hostAliases:
        - ip: 10.20.30.40 # private endpoint IP
          hostnames:
            - your-resource.services.ai.azure.com
```

Keep the public hostname in `decision.url`. The gateway still validates the
provider's TLS certificate against that name. Only the IP it connects to
changes.

`global.hostAliases` takes the same list and is added before the gateway's own
entries. Today only the Firewall gateway pod receives either list. Entries
apply to every container in the pod, and changing them restarts the gateway.

The decision call connects directly and does not go through `global.proxy`, so
the alias applies with a proxy configured. A client that does use the proxy
sends the hostname to the proxy and skips `/etc/hosts`, so when `global.proxy`
is enabled also add the aliased hostnames to `global.proxy.noProxy`.

## Values reference

All paths below are relative to `firewall.firewall.gateway.decision`.

| Value | Default | Gateway environment variable |
| --- | --- | --- |
| `enabled` | `false` | Helm switch for emitting the configuration |
| `doubleCheck` | `false` | `DECISION_SERVICE_DOUBLE_CHECK` |
| `provider` | `typesafe` | `DECISION_SERVICE_PROVIDER` |
| `model` | empty, provider default | `DECISION_SERVICE_MODEL` |
| `url` | hosted providers only, provider default | `DECISION_SERVICE_URL` |
| `auth` | hosted providers only, `api_key` | `DECISION_SERVICE_AUTH` |
| `apiKeyExistingSecret.name` | empty | Secret supplying `DECISION_SERVICE_API_KEY` |
| `apiKeyExistingSecret.key` | `DECISION_SERVICE_API_KEY` | Key in that Secret |
| `cloudflareAccountId` | empty | `DECISION_SERVICE_CLOUDFLARE_ACCOUNT_ID` |
| `microsoftEntraScope` | Microsoft Entra ID only, empty uses the image default | `DECISION_SERVICE_MICROSOFT_ENTRA_SCOPE` |
| `timeoutSeconds` | `8` | `DECISION_SERVICE_TIMEOUT_S` |
| `maxRetries` | `1` | `DECISION_SERVICE_MAX_RETRIES` |
| `retryBackoffSeconds` | `0.25` | `DECISION_SERVICE_RETRY_BACKOFF_S` |
| `healthCacheSeconds` | `30` | `DECISION_SERVICE_HEALTH_CACHE_S` |
| `doubleCheckTimeoutSeconds` | `10` | `DECISION_SERVICE_DOUBLE_CHECK_TIMEOUT_S` |

Zero retries and zero backoff are preserved. The gateway caches the result of
`/v1/decision/health` for `healthCacheSeconds`. Hosted checks can incur charges.
The local provider probes the worker's `/health` without running inference.

The API key stays in the referenced Secret and never enters a ConfigMap or a
chart-generated Secret. Secret changes require restarting the gateway, for
example `kubectl rollout restart deployment/firewall -n neuraltrust`.

Existing `gateway.extraEnv`, `gateway.extraEnvFrom`, and `config.extraEnv`
configuration continues to work with `decision.enabled: false`. When enabling
this block, remove from those locations the `DECISION_SERVICE_*` settings it
manages (every variable in the table above), so the block owns them. Helm
rejects those names in `gateway.extraEnv`. Settings the block does not cover,
such as `DECISION_SERVICE_TRUNCATE_CHARS`, stay in `gateway.extraEnv`. Do not
put API keys in `config.extraEnv`, which is a shared ConfigMap.
