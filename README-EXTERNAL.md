# External (Self-Hosted) Deployment Guide

`external` mode runs the **entire** platform in your cluster — control planes, data planes, the console, and the analytics stack. No
NeuralTrust-hosted control plane and no DataAgent.

Use this guide when payload data, telemetry, and configuration must never leave
your environment. For the default hosted-control-plane path, see the
[hybrid quick start](./README.md#quick-start-hybrid).

## Hybrid vs external


|                         | `hybrid` (default)                                 | `external`                                                |
| ----------------------- | -------------------------------------------------- | --------------------------------------------------------- |
| Console / control plane | Hosted by NeuralTrust                              | `control-plane-app` + `control-plane-api` in your cluster |
| Product selection       | `global.products` flags, at least one `true`       | Opt-out for TrustGate and TrustGuard (`false` removes one); data-plane API opt-in |
| Analytics store         | Hosted, via enrolment-backed OTLP egress           | In-cluster or managed **ClickHouse**                      |
| Telemetry collector     | `clickstack-egress-collector` sidecar on DataAgent | `clickstack-collector` Deployment writing to ClickHouse   |
| DataAgent               | One per enabled product                            | **Never renders**                                         |
| Config-sync             | On by default, needs console tokens                | Data planes do not dial it — configuration lives in PostgreSQL. The control plane still serves the listener; see below |
| Air-gap capable         | No (product OTLP egress is mandatory)              | Yes                                                       |




## Prerequisites

- A Kubernetes 1.23 or later cluster with an ingress controller, and Helm 3.10
  or later. The chart refuses older versions with a message that names them
- **3 nodes of 8 vCPU / 16 GiB** (`c6i.2xlarge`, `Standard_F8s_v2`,
`c4-highcpu-8`) with the NeuralTrust-hosted Firewall, the default. With the
Firewall in-cluster, 4 × 8 vCPU / 32 GiB, or 3 × 8 vCPU / 16 GiB plus 3 L4 GPU
nodes on GPU. Turn cluster autoscaling on. External adds the control plane, ClickHouse, ClickStack
collector, DataCore, and AlertEngine on top of the data path. See
[docs/sizing.md](./docs/sizing.md)
- A base domain you can point at the cluster ingress, plus TLS certificates for
it
- The NeuralTrust registry pull secret in the release namespace, or all images
mirrored into your own registry
- A storage class for the ClickHouse and PostgreSQL volumes



## Quick start



### 1. Create the namespace and image pull secret

```bash
kubectl create namespace neuraltrust

GCR_KEY_FILE=./gcr-keys.json ./create-image-pull-secret.sh --namespace neuraltrust
```



### 2. Create the bootstrap admin Secret

External mode has no hosted console to log into, so the first administrator is
seeded from a Secret. Keys default to `ONPREM_SUPERADMIN_EMAIL` and
`ONPREM_SUPERADMIN_PASSWORD`:

```bash
kubectl create secret generic onprem-superadmin -n neuraltrust \
  --from-literal=ONPREM_SUPERADMIN_EMAIL='admin@example.com' \
  --from-literal=ONPREM_SUPERADMIN_PASSWORD='<strong-password>'
```

Inline `global.superadmin.email` + `password` also works, but those values enter
Helm release history — prefer the Secret. Leaving both unset leaves the bootstrap
admin off entirely.

Unlike hybrid, external needs **no** config-sync tokens and **no** DataAgent
enrolment JWTs. Every other credential is generated on first install and reused
on upgrade while `global.autoGenerateSecrets: true` — see [SECRETS.md](./SECRETS.md).

#### The firewall key

TrustGuard calls the NeuralTrust-hosted Firewall by default. Ask NeuralTrust for
this install's firewall key (`FIREWALL_JWT`) before installing; NeuralTrust sends
it over a secure channel. Store it as:

```bash
kubectl create secret generic trustguard-firewall -n neuraltrust \
  --from-literal=FIREWALL_JWT='<firewall-key-from-neuraltrust>'
```

To run the Firewall in your cluster instead, skip this and set
`global.firewall.deploy: true` in step 3.

#### Why two `*-configsync-tls` Secrets appear anyway

A default external install creates `agentgateway-configsync-tls` and
`trustguard-configsync-tls` even though config-sync is not in use. They are not
leftovers, and their presence does not mean config-sync is enabled.

The two halves are separately gated:

| | State in a default external install |
|---|---|
| Config-sync **client** (data planes dial the control plane) | **Off.** Configuration is read from PostgreSQL, and no console token is needed |
| Config-sync **server** (control plane listens on gRPC `:8083`) | **Always started**, and under a deployed `config.appEnv` — `prod`, `production`, `staging` or `stage` — it refuses to boot without a TLS keypair |

So the Secrets exist because the *server* always starts, not because anything
dials it. Both control planes hard-fail without them: TrustGate at
`pkg/container/modules/control_config_sync.go` and TrustGuard at
`internal/container/modules/control_config_sync.go` both return an invalid-config
error when `CONFIG_SYNC_GRPC_TLS_CERT` / `_KEY` are unset in a deployed
environment. The chart generates a self-signed CA and server certificate for
exactly this reason, and never rotates them.

You do not need to do anything with these Secrets. Two consequences worth knowing:

- Setting `configSync.grpcTls.autoGenerate: false` without supplying
  `configSync.grpcTls.existingSecret` is rejected at render time, because the
  control plane could not start.
- Turning on in-cluster control-plane → data-plane sync is supported and needs no
  new certificates: set `agentgateway.configSync.enabled: true` (and/or the
  TrustGuard equivalent). The TLS material is already there. That is a deliberate
  option, not the default.

### 3. Write your values file

`[values-external.yaml.example](./values-external.yaml.example)` is the
tracked minimal external overlay:

```yaml
global:
  deploymentMode: "external"
  platform: "kubernetes" # aws | gcp | azure | openshift | kubernetes
  domain: "platform.example.com"
  superadmin:
    existingSecret:
      name: "onprem-superadmin"

trustguard:
  firewall:
    jwtExistingSecret:
      name: "trustguard-firewall"
```

`global.products` flags are not needed — external deploys TrustGate and
TrustGuard unless one is set to `false`. For a TrustGuard-only install, layer
[`values-external-trustguard-only.yaml.example`](./values-external-trustguard-only.yaml.example)
on top: it sets `global.products.trustgate: false`, which removes TrustGate, the
in-cluster firewall's complexity worker and the MCP OAuth / Admin API
machine-credential keys.

**data-plane API is opt-in.** `data-plane-api`, the TrustTest red-teaming and
evaluation API, deploys only with `global.products.dataPlane: true` (layer
[`values-red-teaming.yaml.example`](./values-red-teaming.yaml.example)). TrustTest
may change or be removed in a future release. The console does not need it:
runtime activity and requests are read through DataCore, and audit events leave
the console as OTLP log records read back in Telemetry → Logs (see
[docs/observability.md](./docs/observability.md)).

> **Upgrading an install that uses TrustTest red teaming?** Earlier releases
> deployed `data-plane-api` in external and saas unless `dataPlane` was `false`.
> Add `global.products.dataPlane: true` to your values before upgrading, or
> `helm upgrade` removes it. Installs made with `ntctl` already carry the flag.

### 4. Install

```bash
helm upgrade --install neuraltrust-platform \
  oci://europe-west1-docker.pkg.dev/neuraltrust-app-prod/helm-charts/neuraltrust-platform \
  --version <VERSION> \
  --namespace neuraltrust --create-namespace \
  -f values-external.yaml.example
```



### 5. Verify

```bash
kubectl get pods -n neuraltrust
kubectl get ingress -n neuraltrust
```

Default hostnames derive from `global.domain`:


| Service               | Host                                    |
| --------------------- | --------------------------------------- |
| Console (web app)     | `app.<domain>`                          |
| Control-plane API     | `api.<domain>`                          |
| TrustGate LLM gateway | `gateway.<domain>` and `*.llm.<domain>` |
| TrustGate MCP         | `mcp.<domain>` and `*.mcp.<domain>`     |
| TrustGate Admin       | `admin.<domain>`                        |
| TrustGuard            | `trustguard.<domain>`                   |
| TrustGuard Admin      | `trustguard-admin.<domain>`             |
| data-plane API (opt-in) | `data-plane-api.<domain>`             |


Point DNS at the ingress address, then log in at `https://app.<domain>` with the
bootstrap admin credentials from step 2 and rotate the password.

## What external deploys

External runs the whole platform in your cluster — both control planes and the
data path. With the defaults in `values-external.yaml.example`, the release
contains:

**TrustGate** (values key `agentgateway:`; Kubernetes names stay `agentgateway-`*)


| Workload             | Role                        |
| -------------------- | --------------------------- |
| `agentgateway-admin` | Control plane and admin API |
| `agentgateway-proxy` | LLM gateway runtime         |
| `agentgateway-mcp`   | MCP gateway runtime         |


**TrustGuard and Firewall**


| Workload                                                                                                                     | Role                                                        |
| ---------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------- |
| `trustguard-control-plane`                                                                                                   | Policy and admin API                                        |
| `trustguard-data-plane`                                                                                                      | `/v1/guard` evaluation runtime                              |
| `firewall`                                                                                                                   | NeuralTrust Firewall model server, only with `global.firewall.deploy: true` |
| `prompt-jailbreak-worker`, `toxicity-worker`, `indirect-prompt-injections-worker`, `topic-guard-worker`, `complexity-worker`, `dlp-worker`, `multiturn-guard-worker` | Per-detector Firewall workers, only with `global.firewall.deploy: true` |

By default TrustGuard calls the NeuralTrust-hosted Firewall over outbound HTTPS
(`firewall.neuraltrust.ai` or `firewall.us.neuraltrust.ai`, or Private Service
Connect), which scores the text it receives and stores none of it.


**Platform control plane**


| Workload            | Role                                                              |
| ------------------- | ----------------------------------------------------------------- |
| `control-plane-api` | Platform API                                                      |
| `control-plane-app` | Console web application; runs Prisma migrations and seed on start |
| `data-plane-api`    | TrustTest evaluation API over ClickHouse; opt-in (`global.products.dataPlane: true`) |


**Analytics and alerting**


| Workload                                                         | Role                                                          |
| ---------------------------------------------------------------- | ------------------------------------------------------------- |
| `clickstack-collector` (values key `clickstack-otel-collector:`) | Receives product OTLP on 4317/4318, writes to ClickHouse      |
| `clickhouse`                                                     | Analytics store (StatefulSet, external mode only)             |
| `datacore`                                                       | Residency and analytics queries over landed telemetry         |
| `alertengine-api` / `alertengine-worker`                         | Rule evaluation, alert state, SIEM and integration forwarding |


**Datastores and setup** — all in-cluster by default, see [Datastores](#datastores)


| Workload                                     | Role                                        |
| -------------------------------------------- | ------------------------------------------- |
| `control-plane-postgresql`                   | PostgreSQL for every service that needs one |
| `redis`                                      | Shared cache and queue                      |
| `neuraltrust-platform-mcp-signing-key` (Job) | Generates the MCP signing key on install    |


Absent in external: `dataagent`, `dataagent-trustguard`, and the
`clickstack-egress-collector` sidecar. External never enrols a DataAgent.
Every component above renders unless its product is turned off with
`global.products.<name>: false`.

The analytics path is:

```text
OTLP senders -> ClickStack OTel Collector -> ClickHouse
                                            |-> DataCore
                                            `-> AlertEngine -> SIEM/integrations
```

AlertEngine is the supported detection, SIEM, and integration path for external
deployments. See
`[docs/observability.md](./docs/observability.md)`.

## Datastores

External mode uses PostgreSQL, Redis, **and** ClickHouse. All three deploy
in-cluster by default.

Unlike hybrid's single shared PostgreSQL role, each external service owns its own
database and migrations, named by the per-service `*.database.name` /
`*.database.user`. The **endpoint** is shared: since chart 2.6.0 an empty
per-service `host`, `port` or `sslMode` (and `host`, `port`, `username`, `tls`
under `*.redis`) inherits from `global.postgresql` / `global.redis` before
falling back to the in-cluster Service names. So a managed datastore is named
once:

```yaml
global:
  postgresql:
    deploy: false
    host: "postgres.example.com"
    port: "5432"
    sslMode: "require"
  redis:
    deploy: false
    host: "redis.example.com"
    tls: "true"

  clickhouse:
    host: "clickhouse.example.com"
    httpPort: "8443"
    nativePort: "9440"
    user: "neuraltrust"
    tls: true
    existingSecret:
      name: "managed-clickhouse"
      key: "password"

infrastructure:
  clickhouse:
    deploy: false
```

ClickHouse needs two ports because the consumers split by protocol: DataCore,
AlertEngine and watchdog speak the **native** protocol, while data-plane-api and
the ClickStack collector use **HTTP**. A managed endpoint that only exposes TLS
still needs both named — usually its TLS port for each.

`infrastructure.clickhouse.deploy: false` stops the in-cluster ClickHouse from
rendering; `global.clickhouse` says where to reach the real one. Both are needed.

> **Changed in 2.14:** the endpoint used to be named under
> `infrastructure.clickhouse.external`, which never worked — `.Values.infrastructure`
> is an umbrella key that no subchart can read, so three of the five consumers
> ignored it and kept dialling the in-cluster Service that `deploy: false` had just
> removed. That block is now inert, and setting it without a real endpoint elsewhere
> fails the render rather than misconfiguring the install silently.

Add a per-service `database:` / `redis:` / `clickhouse:` block only to send one
service somewhere else — it still takes precedence over the global.

The **passwords** need not live in a values file at all. Name a Secret you created
under `<service>.database.existingSecret` (or `.redis.existingSecret`) and the
chart omits that key from the Secret it renders, having each pod read yours
through a `secretKeyRef` instead — so the credential stays out of values and out
of Helm release history:

```yaml
agentgateway:
  database:
    existingSecret:
      name: "external-postgresql"
      key: "AGENTGATEWAY" # key is configurable, so one Secret serves every role
```

An inline `password` alongside the hook is rejected at render.

Since chart 2.8.0 the control-plane role is covered too, by
`global.postgresql.passwordSecret` — the same shape, only global, and only
against a managed instance:

```yaml
global:
  postgresql:
    deploy: false
    host: "postgres.example.com"
    passwordSecret:
      name: "external-postgresql"
      key: "CONTROL_PLANE"
```

The chart then writes every `postgresql-secrets` key except the password and the
Prisma URL, drops the connection-string environment entries entirely so a stale
URL cannot outrank your Secret, and `control-plane-app` assembles its own
connection from the parts — so the app image has to carry
`scripts/postgres-password-url.mjs`, which the migration step needs. With every
hook in place a managed external values file holds no credential at all. See
[Datastore credentials without values](./SECRETS.md#datastore-credentials-without-values).

Who creates the PostgreSQL roles and databases depends on whose instance it is:

- **The chart's own PostgreSQL** (`global.postgresql.deploy: true`, the default):
  since chart 2.7.0 a `control-plane-postgresql-bootstrap` Job creates each role
  with the password the service's Secret already holds, creates the database owned
  by it, and grants it the `public` schema. Nothing to pre-create, and nothing to
  replay after a password rotation — the Job re-aligns roles on every upgrade.
- **A managed instance**: pre-create every role and database yourself. The Job is
  not rendered when `global.postgresql.host` names another instance, when `deploy`
  is false, or under IAM auth, so the chart never issues DDL against an instance
  it does not own. Make each role the owner of its database. Two services
  create a schema when they migrate, so a role of theirs that does not own its
  database needs `GRANT CREATE ON DATABASE <db> TO <role>;`:
  - the console's role (`POSTGRES_USER` in `postgresql-secrets`), which creates
    `inventory`. Without the grant the console's `init-db` fails and the
    console does not start.
  - TrustGuard's role (`trustguard.database.user`, default `trustguard`), which
    creates `v2`. Without the grant the TrustGuard control plane exits at
    startup; on an upgrade the rollout stalls while the old pods keep serving.

  On a first install, before any workload starts, a
  `postgresql-schema-preflight` hook Job logs in as both roles and fails the
  install, naming the `GRANT` to run, when one of them lacks `CREATE`. It only
  reads. Host, role and database come from your values; a password is checked
  when it is in your own Secret (`global.postgresql.passwordSecret`,
  `trustguard.database.existingSecret`), and skipped when the chart stores it,
  because hooks run before the chart's Secrets exist. A login it cannot make is
  logged and skipped. `global.postgresql.schemaPreflight.enabled` is `auto` by
  default (first install and `helm template`); `true` also checks every
  upgrade, and `false` turns it off.

  For Cloud SQL or AlloyDB with IAM database auth instead of passwords,
  see
  [Optional IAM DB auth (GCP)](./SECRETS.md#full-secret-catalog).

DataCore, AlertEngine, the ClickStack collector, and `data-plane-api` (when opted in) all read one
shared ClickHouse credential; point their `clickhouse.existingSecret` at your
secret when using a managed cluster. Complete pattern:
`[values-managed-datastores.yaml.example](./values-managed-datastores.yaml.example)`.

### Sizing the ClickHouse volume

In-cluster ClickHouse defaults to a 50 GiB volume with a ~4 GiB memory request.
50 GiB suits evaluation and light traffic, not production.

> [!WARNING]
> Set `clickhouse.persistence.size` before the first install. Kubernetes does
> not let a StatefulSet's volume size change, so changing the value later makes
> `helm upgrade` (and an Argo CD or Flux sync) fail. Growing an existing volume
> takes the manual steps below.

For production, size the volume from your own traffic:

1. Run the platform under representative traffic, and record the data size
   once a day for a few days. The difference between days is your daily
   growth:

   ```sql
   SELECT database, formatReadableSize(sum(bytes_on_disk)) AS size
   FROM system.parts
   WHERE active
   GROUP BY database ORDER BY sum(bytes_on_disk) DESC;
   ```

2. Multiply the daily growth by the number of days you keep data, and at
   least double it: merges and analytics queries need free space, and ClickHouse
   stops writing when the disk fills.
3. Use a StorageClass with `allowVolumeExpansion: true`, so the volume can grow
   later without moving data.

```yaml
clickhouse:
  persistence:
    size: 200Gi
    storageClass: "<expandable-storage-class>"
```

To grow the volume of an existing install, on a StorageClass that allows
expansion:

```bash
# 1. Grow the claim itself.
kubectl -n <namespace> patch pvc data-clickhouse-0 \
  -p '{"spec":{"resources":{"requests":{"storage":"200Gi"}}}}'
# 2. Remove the StatefulSet object but keep its pod and volume running.
kubectl -n <namespace> delete statefulset clickhouse --cascade=orphan
# 3. Upgrade with the new size, which recreates the StatefulSet.
helm upgrade <release> <chart> -n <namespace> -f <values> \
  --set clickhouse.persistence.size=200Gi
```

Then put the new size in your values file, so later upgrades keep it.

### Encryption at rest

ClickHouse and PostgreSQL volumes are encrypted when their StorageClass is. Set
`global.storageClass` to an encrypted class before the first install. See
[docs/encryption-at-rest.md](./docs/encryption-at-rest.md).

### ClickHouse system logs

ClickHouse records its own activity in `system.*_log` tables. The chart keeps
those logs for 7 days and turns off the noisiest ones:

```yaml
clickhouse:
  systemLogs:
    ttlDays: 7          # how long kept logs stay
    disabled:           # logs ClickHouse does not write at all
      - trace_log
      - text_log
      - opentelemetry_span_log
      - processors_profile_log
      - query_metric_log
      - query_thread_log
```

`clickhouse.systemLogs.enabled: false` restores ClickHouse's defaults, where
every log is on and nothing expires. `clickhouse.extraConfig` takes any other
server setting as a `<clickhouse>` XML document.

The chart never drops tables. When these settings change, ClickHouse renames
the previous table (`system.query_log` becomes `system.query_log_0`) and keeps
its data, and it keeps the table of a log that was turned off. To get that
space back after an upgrade or a change, list what is left:

```sql
SELECT name, formatReadableSize(total_bytes) AS size
FROM system.tables
WHERE database = 'system' AND engine LIKE '%MergeTree'
  AND (match(name, '_log_[0-9]+$') OR name IN ('trace_log', 'text_log',
       'opentelemetry_span_log', 'processors_profile_log', 'query_metric_log',
       'query_thread_log'))
ORDER BY total_bytes DESC;
```

and drop each one you no longer need:

```bash
kubectl -n <namespace> exec clickhouse-0 -c clickhouse -- \
  clickhouse-client --query "DROP TABLE system.query_log_0 SYNC"
```

## Service mesh

The platform runs in an Istio mesh with STRICT mutual TLS when the mesh uses
native sidecars (Kubernetes 1.29 or later). Classic sidecars are not supported:
pods that migrate or wait for a database in an init container stay in `Init`,
and Jobs never finish. Settings, outbound rules for the hosted Firewall, and
what `istioctl analyze` reports:
[docs/pod-metadata.md](./docs/pod-metadata.md#service-mesh-istio).

## Air-gapped and disconnected clusters

```yaml
global:
  deploymentMode: "external"
  imageRegistry: "<registry>/neuraltrust"
  firewall:
    deploy: true   # no path to the NeuralTrust-hosted Firewall
```

A disconnected cluster cannot reach the NeuralTrust-hosted Firewall, so it runs
the Firewall in-cluster; mirror the `firewall-cpu` (or `firewall-gpu`) image too.

Mirror **every** required image, including the ClickHouse and ClickStack
collector images. With `global.observability` off, `imageRegistry`
rewrites the full external image set on its own — verify with
`helm template ... | grep image:`. If you enable `global.observability`, also
override `global.observability.collector.image.repository`; that one repository
is pinned in full and `imageRegistry` does not rewrite it.

Create the pull Secret for your mirror as `gcr-secret`, the name every component
defaults to, or name it in `global.imagePullSecrets` — every component falls back
to that list before the default. The umbrella collector keeps collecting locally, ClickStack keeps
writing to your ClickHouse, and AlertEngine keeps forwarding to destinations
reachable from the cluster.

The hybrid network allowlist in `[docs/hybrid-network.md](./docs/hybrid-network.md)`
does **not** apply. With the Firewall in-cluster, external needs no outbound
path to NeuralTrust; with the hosted Firewall, the default, it needs only the
Firewall host on 443.

## Platform and ingress

`global.platform` selects provider-specific ingress and security behavior
(`gcp`, `aws`, `azure`, `openshift`, `kubernetes`). On OpenShift, layer the
external overlay over the OpenShift values:

```bash
helm upgrade --install neuraltrust-platform <chart> \
  --namespace neuraltrust \
  -f values-openshift.yaml \
  -f values-external.yaml.example \
  --set global.domain=apps.example.com
```

See [README-OPENSHIFT.md](./README-OPENSHIFT.md) for Routes, wildcard Route
prerequisites, and Security Context Constraints.

## Optional components

- umbrella OTel Collector: portable cluster observability, separate from
ClickStack
- AlertEngine: set `alertengine.enabled: false` to omit rule evaluation and SIEM
forwarding

**Firewall follows TrustGuard.** By default TrustGuard calls the
NeuralTrust-hosted Firewall with the key NeuralTrust issues for the install
(`trustguard.firewall.jwtExistingSecret`). `global.firewall.deploy: true` runs
it in this cluster instead; `deploy: false` with `global.firewall.baseURL` and
its `JWT_SECRET` points at a firewall you already run. In-cluster, the choice
is CPU workers (default) or GPU via
`[values-dataplane-gpu.yaml.example](./values-dataplane-gpu.yaml.example)`.

### Product newsletter

Off by default. When on, the console asks each user once whether they want
NeuralTrust's product update emails; they can change the answer later in
Account settings. Only users who say yes are sent to NeuralTrust's PostHog
project, with their email and their answer. Nothing is sent for anyone else,
and no product analytics leave the cluster.

```yaml
global:
  productUpdates:
    enabled: true
    projectKey: "phc_..."   # given by NeuralTrust with your release
```

The console then needs outbound HTTPS to `eu.i.posthog.com`, or
`us.i.posthog.com` with `global.saasRegion: us`, through `global.proxy` when
that is on. Leave it off on air-gapped clusters.

## Validate before rollout

```bash
helm lint <chart> -f values-external.yaml.example
helm template neuraltrust-platform <chart> \
  --namespace neuraltrust \
  -f values-external.yaml.example > /tmp/rendered-external.yaml
```

Add `--api-versions route.openshift.io/v1` when rendering for OpenShift.

## Upgrades

> **The Firewall is now NeuralTrust-hosted by default.** An install that runs it
> in-cluster and should keep it must add `global.firewall.deploy: true` before
> upgrading. Otherwise ask NeuralTrust for the firewall key and create
> `trustguard-firewall` first. With neither, `helm upgrade` fails and names both
> options.

Generated secrets are reused through Helm `lookup`. Deployment engines that
cannot use `lookup` should pre-create secrets and set
`global.preserveExistingSecrets: true` — in external mode that requires
`AUTH_SECRET` to already exist in `control-plane-secrets`.
Persistent volume claims are retained by default. Review release notes before
each upgrade.

## Further reading

- [Hybrid quick start](./README.md#quick-start-hybrid)
- [OpenShift guide](./README-OPENSHIFT.md)
- [Deployment guide](./DEPLOYMENT.md)
- [Secrets management](./SECRETS.md)
- [Values scenarios](./VALUES_SCENARIOS.md)
- [Architecture and topology contract](./docs/architecture.md)
- [Observability and self-healing](./docs/observability.md)
- [Cluster sizing](./docs/sizing.md)
- Public docs: [External (self-hosted)](https://docs.neuraltrust.ai/neuraltrust/deployment/external) ·
[Deployment models](https://docs.neuraltrust.ai/neuraltrust/deployment/deployment-models) ·
[Configuration](https://docs.neuraltrust.ai/neuraltrust/deployment/configuration) ·
[Sizing](https://docs.neuraltrust.ai/neuraltrust/deployment/sizing)

---

**Looking for v1?** The legacy TrustGate/Kafka line ended at [v1.14.16](https://github.com/NeuralTrust/neuraltrust-platform/releases?page=3#release-v1.14.16) — install it with `--version ~1.14.0`.