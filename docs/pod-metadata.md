# Pod labels and annotations

Add your own labels and annotations to every pod the chart runs:
- Deployments
- StatefulSets
- hook Jobs
- CronJobs

Common uses are a group label that a NetworkPolicy selects on, a cost-allocation
label, and an annotation a mesh or an agent reads.

Set them once in values:

```yaml
global:
  podLabels:
    example.com/communication-flow: platform
  podAnnotations:
    example.com/owner: platform-team
```

They go on `spec.template.metadata` only, never on a selector. Each change rolls
the affected pods on the next `helm upgrade`, and no resource is renamed or
replaced. The one exception is the PostgreSQL bootstrap Job, which is covered
below. With both maps empty, the render is the same as without them.

## Precedence

Each pod merges these layers. When two layers set the same key, the later one wins.

| Layer | Values | Applies to |
|---|---|---|
| 1 | `global.podLabels`, `global.podAnnotations` | Every pod |
| 2 | The component's own `podLabels`, `podAnnotations` (table below) | That component's pods |
| 3 | `global.jobs.podLabels`, `global.jobs.podAnnotations` | Job and CronJob pods only |
| 4 | Keys the chart sets itself | Always win |

Component keys:

| Component | Values |
|---|---|
| A subchart: `agentgateway`, `trustguard`, `firewall`, `alertengine`, `datacore`, `dataagent`, `databridge`, `clickhouse`, `clickstack-ingest-gateway`, `clickstack-otel-collector`, `control-plane-api`, `control-plane-app`, `data-plane-api`, `watchdog` | `<subchart>.podLabels`, `<subchart>.podAnnotations` |
| One DataAgent | `agentgateway.dataagent.*` or `trustguard.dataagent.*` |
| In-cluster PostgreSQL and its bootstrap Job | `global.postgresql.podLabels`, `global.postgresql.podAnnotations` |
| In-cluster Redis | `global.redis.podLabels`, `global.redis.podAnnotations` |
| OpenTelemetry collector | `global.observability.collector.podLabels`, `global.observability.collector.podAnnotations` |

A subchart's map covers every pod in it: for example, the admin, proxy and MCP
pods for `agentgateway`, and the gateway and every worker for `firewall`.

## Reserved keys

The render fails with the values path when a map sets a key the chart owns:

- **Labels:** `app.kubernetes.io/*`, `helm.sh/*`, `app`, `plane` and
  `azure.workload.identity/use`. Some of these are selectors, which Kubernetes
  never lets you change on a live Deployment.
- **Annotations:** `checksum/*`, which the chart uses to roll pods when their
  configuration changes.

## Service mesh (Istio)

The chart runs inside an Istio mesh with **native sidecars** and STRICT mutual
TLS. Validated with Istio 1.32 on Kubernetes 1.34, with and without the Istio
CNI plugin, for an external install that runs TrustGuard, the control plane,
the data plane, DataCore, AlertEngine and the in-cluster PostgreSQL, Redis and
ClickHouse.

### Use native sidecars

Native sidecars need Kubernetes 1.29 or later. The proxy starts before the
pod's init containers and stops when a Job's main container finishes. Several
pods do real work in init containers before they start: `control-plane-app`
applies its database migrations, `data-plane-api` applies its ClickHouse
migrations, and most services wait for PostgreSQL or ClickHouse. With native
sidecars all of them reach the network, and the chart's Jobs complete without
any opt-out.

Turn them on mesh-wide in the Istio installation (`ENABLE_NATIVE_SIDECARS=true`
on istiod), or for this chart's pods only:

```yaml
global:
  podAnnotations:
    sidecar.istio.io/nativeSidecar: "true"
```

`global.podAnnotations` reaches every pod the chart renders, Jobs included.

### Classic sidecars are not supported

With a classic sidecar, the proxy starts only after every init container has
finished. Where traffic is redirected before init containers run, as with the
Istio CNI plugin, the init containers that reach PostgreSQL or ClickHouse wait
for a proxy that is not there yet, and the pods stay in `Init`. A classic
sidecar also never exits, so a Job pod never finishes: the install or upgrade
waits on the secrets generator and the PostgreSQL bootstrap until it times out.
Excluding ports from redirection or running init containers as the proxy's
user (UID 1337) gets past the first problem, but sends that traffic without
mutual TLS, which STRICT rejects.

If you must keep classic sidecars, leave Jobs out of the mesh, and expect the
init containers to fail wherever the CNI plugin is in use:

```yaml
global:
  jobs:
    podAnnotations:
      sidecar.istio.io/inject: "false"
```

### Outbound traffic

TrustGuard calls the hosted Firewall (`firewall.neuraltrust.ai`, or
`firewall.us.neuraltrust.ai`) unless the Firewall runs in-cluster. With Istio's
default `outboundTrafficPolicy: ALLOW_ANY` that works as is. With
`REGISTRY_ONLY`, declare the host:

```yaml
apiVersion: networking.istio.io/v1
kind: ServiceEntry
metadata:
  name: neuraltrust-firewall
spec:
  hosts: ["firewall.neuraltrust.ai"]
  location: MESH_EXTERNAL
  resolution: DNS
  ports:
    - number: 443
      name: https
      protocol: TLS
```

Declare any other external host the same way: a managed database, an OpenID
provider, or an image registry the services call at runtime.

### What `istioctl analyze` reports

Expect `IST0118` Info messages for the ClickHouse `native`, PostgreSQL
`postgresql` and collector `otlp` / `otlp-http` Service ports. The names do not
follow Istio's protocol prefixes, so Istio detects the protocol from the
traffic, which works for all four. They are not warnings.

## PostgreSQL bootstrap Job

A Job's pod template cannot change in place, so the bootstrap Job's name includes
a hash of its pod inputs. Setting labels or annotations that reach it renames the
Job once, and Helm replaces it. The Job runs once more, as it does on every new
chart version, which is harmless. Installs that never set these maps keep their
Job name.
