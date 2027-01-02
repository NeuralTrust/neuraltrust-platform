# Cluster sizing (defaults)

Kubernetes schedules a pod only onto a node with enough unreserved capacity to
cover the pod's resource **requests**. Cluster size is therefore set by the
chart's default requests rather than by traffic: the node counts below are the
smallest pools on which every component of a new installation can be scheduled.
Treat them as the minimum of an autoscaling node pool, and let the cluster add
nodes as load grows.

## Minimum node pools

| Scenario | Firewall on CPU | Firewall on GPU |
|---|---|---|
| Hybrid, all products or TrustGuard only, hosted Firewall (default) | **2** × 8 vCPU / 16 GiB | — (no Firewall here) |
| Hybrid, all products, in-cluster Firewall | **3** × 8 vCPU / 32 GiB | **2** × 8 vCPU / 16 GiB + **3** × L4 GPU nodes |
| Hybrid, TrustGuard only, in-cluster Firewall | **3** × 8 vCPU / 32 GiB | **2** × 8 vCPU / 16 GiB + **3** × L4 GPU nodes |
| Hybrid, TrustGate only | **2** × 8 vCPU / 16 GiB | — (no Firewall) |
| External or SaaS, hosted Firewall (default) | **3** × 8 vCPU / 16 GiB | — (no Firewall here) |
| External or SaaS, in-cluster Firewall | **4** × 8 vCPU / 32 GiB | **3** × 8 vCPU / 16 GiB + **3** × L4 GPU nodes |

| Node | AWS | Azure | GCP |
|---|---|---|---|
| 8 vCPU / 32 GiB | `m6i.2xlarge` | `Standard_D8s_v5` | `e2-standard-8` |
| 8 vCPU / 16 GiB | `c6i.2xlarge` | `Standard_F8s_v2` | `c4-highcpu-8` |
| L4 GPU node: 8 vCPU / 32 GiB, one NVIDIA L4 | `g6.2xlarge` | No L4 size; not validated | `g2-standard-8` |

Each count allows for the cluster's own components — the node's system
reservation, DaemonSets, and kube-system — and keeps total requests at or below
85 % of allocatable capacity. The remaining 15 % absorbs the extra pod a rolling
upgrade creates. With one node fewer, the installation cannot be scheduled.
Where a single node would be enough, the table specifies two, so that the two
replicas of the request path run on different nodes.

**Enable cluster autoscaling.** Set each node pool's minimum to the count above
and its maximum at least two nodes higher. Capacity for additional replicas,
upgrades, and node failures is then added when it is needed, rather than
provisioned in advance.

## Firewall on GPU

The [optional NeuralTrust decision worker](./firewall-decision.md) adds one
exclusive NVIDIA L4 per replica, with requests of 1 vCPU and 4 GiB RAM. Size
it separately from the shared detector pool below. The counts in this guide
exclude the decision worker.

Start from [`values-dataplane-gpu.yaml.example`](../values-dataplane-gpu.yaml.example),
which also runs the Firewall in-cluster (`global.firewall.deploy: true`; every
mode otherwise uses the NeuralTrust-hosted one). With it, each Firewall worker requests 1 vCPU, 4 GiB, and one GPU, and is
scheduled onto the GPU pool; the Firewall gateway and every other component stay
on the CPU pool. The GPU pool needs:

- The NVIDIA device plugin, with the nodes tainted `nvidia.com/gpu:NoSchedule`
  and labelled `accelerator: nvidia`, or the selector you set in the example.
- **One GPU slot per worker pod.** Every worker pod requests one GPU
  (`nvidia.com/gpu: 1`): eleven with all products, ten with TrustGuard only.
  Without sharing, every worker needs a GPU of its own. Share each GPU among
  several **CUDA MPS clients** instead, and size the pool so that its slots
  (GPUs × MPS clients per GPU) are at least the number of worker pods.
- **MPS clients per GPU, set by pinned memory.** How many clients a GPU holds is
  bounded by the device memory each client may pin,
  `firewall.firewall.config.cudaMpsPinnedDeviceMemLimit`:

  > clients per GPU × `cudaMpsPinnedDeviceMemLimit` ≤ the GPU's memory

  | `cudaMpsPinnedDeviceMemLimit` | Clients per NVIDIA L4 (24 GB) | Fits |
  |---|---|---|
  | `3500M`, the chart default | 6 | TrustGuard only (ten worker pods) and all products (eleven) on **two** L4 nodes |
  | `6000M`, as in the example | 4 | TrustGuard only and all products on **three** L4 nodes |

  The GPU column of the node-pool table above assumes the example's four
  clients per GPU. With the chart default, both fit on two L4 nodes.
- **The node pool's MPS client count must match.** On GKE, set the node pool's
  GPU sharing strategy to `MPS` with `max_shared_clients_per_gpu`; on EKS,
  enable MPS sharing in the NVIDIA device plugin with that many replicas. GKE
  accepts the sharing settings only when the node pool is created, so decide
  the count first: changing it means a new pool.
- **A boot disk of 100 GB or more.** The `firewall-gpu` image is about 10 GB
  compressed and 20–25 GB unpacked. On a smaller disk the node goes into
  `DiskPressure` during the pull and evicts pods.

## What the chart requests

These totals sum the requests of every replica and sidecar in the default
render, with the request path at two replicas and PostgreSQL and Redis running in
the cluster. Values are rounded up to whole vCPU and GiB.

| Scenario | Firewall on CPU | Firewall on GPU: CPU pool | Firewall on GPU: GPU pool |
|---|---|---|---|
| Hybrid, TrustGate and TrustGuard, hosted Firewall (`values-required.yaml`) | 4 vCPU / 8 GiB | — | — |
| Hybrid, TrustGate and TrustGuard, in-cluster Firewall | 15 vCPU / 42 GiB | 4 vCPU / 9 GiB | 11 vCPU / 40 GiB, 11 GPU shares |
| Hybrid, TrustGuard only, hosted Firewall | 2 vCPU / 5 GiB | — | — |
| Hybrid, TrustGuard only, in-cluster Firewall | 13 vCPU / 36 GiB | 3 vCPU / 6 GiB | 10 vCPU / 36 GiB, 10 GPU shares |
| Hybrid, TrustGate only | 3 vCPU / 6 GiB | — | — |
| External, hosted Firewall (`values-external.yaml.example`) | 9 vCPU / 17 GiB | — | — |
| External, in-cluster Firewall | 20 vCPU / 51 GiB | 9 vCPU / 18 GiB | 11 vCPU / 40 GiB, 11 GPU shares |
| SaaS, hosted Firewall (central control plane) | 9 vCPU / 18 GiB | — | — |
| SaaS, in-cluster Firewall | 21 vCPU / 52 GiB | 10 vCPU / 19 GiB | 11 vCPU / 40 GiB, 11 GPU shares |

- **Managed PostgreSQL and Redis** lower memory requests by 2 GiB.
- **SaaS** is External plus two DataBridge and two ingest-gateway replicas.
- **Excluded:** the node's system reservation, DaemonSets, kube-system, and your
  ingress controller or Gateway. The node counts above already allow for them.
- **data-plane-api** (TrustTest red teaming) is opt-in in every mode and not in
  these totals. `global.products.dataPlane: true` adds 2 vCPU / 6 GiB (two
  replicas). When it runs evaluations as Kubernetes Jobs (`k8sJobs.enabled`, off
  by default), each Job adds up to 1 vCPU / 3 GiB while it runs.

Requests describe what the scheduler reserves, not the throughput an
installation sustains. Measure under your own traffic before tuning.

## What drives capacity

| Area | Default request / limit | Notes |
|---|---|---|
| Firewall CPU workers (in-cluster Firewall only) | 1 vCPU / 3 GiB each; limit 2 vCPU / 4 GiB | Seven Deployments and eleven pods with all products (`topic-guard`, `prompt-jailbreak`, `dlp` and `multiturn-guard` run two replicas each); six and ten with TrustGuard only, which drops `complexity`. `topic-guard`, `dlp` and `multiturn-guard` are limited at 5 GiB. The optional `shell-risk` worker is off by default and not counted |
| `data-plane-api` (opt-in) | 1 vCPU / 3 GiB per replica, two replicas; limit 2 vCPU / 6 GiB | Only with `global.products.dataPlane: true`. Runs evaluations in-process unless `k8sJobs` is on |
| ClickHouse (External, SaaS) | 1 vCPU / 4 GiB; limit 4 vCPU / 8 GiB | 50 GiB volume by default, for evaluation. Size production before the first install: the volume cannot change size through the chart later ([README-EXTERNAL.md](../README-EXTERNAL.md#sizing-the-clickhouse-volume)) |
| In-cluster PostgreSQL | 500m / 2 GiB | Prefer managed stores in production |
| In-cluster Redis | 100m / 128 MiB | Prefer managed stores in production |

Measured on CPU workers in a single-tenant cluster, load tests included, the
heaviest Firewall worker (`indirect-prompt-injections`) peaked at 3 GiB of
memory and the others stayed under it. To shrink the Firewall, leave out the
detectors you do not use before lowering any worker's memory request.

## Tuning

- **Scale out** the request path (`agentgateway` proxy / MCP, TrustGuard data
  plane) with `replicas`, or enable HPA when the cluster has metrics.
- **Right-size** the Firewall by running only the detectors you use.
- **Use managed PostgreSQL and Redis** so datastore capacity is independent of
  the node pool ([`values-managed-datastores.yaml.example`](../values-managed-datastores.yaml.example)).
- **Pin workloads** to a dedicated pool with `global.nodeSelector` /
  `global.tolerations`.

## Protect the in-cluster datastores during upgrades

PostgreSQL, ClickHouse and Redis each run as one pod, which an upgrade stops
before it starts the new one. On a cluster with little spare memory, the extra
application pods of the same upgrade can take the freed memory first. The
datastore then stays `Pending`, and everything that needs it fails until the
upgrade times out.

A PriorityClass prevents that: the scheduler evicts lower-priority pods to make
room for the datastore. Create one, then name it in your values:

```yaml
apiVersion: scheduling.k8s.io/v1
kind: PriorityClass
metadata:
  name: neuraltrust-datastores
value: 1000
globalDefault: false
description: NeuralTrust in-cluster datastores
```

```yaml
global:
  datastorePriorityClassName: neuraltrust-datastores
```

- Create the class before the upgrade. Kubernetes refuses pods that name a class
  that does not exist.
- The scheduler can evict any pod with a lower priority on a node the datastore
  can run on, in any namespace. Pods without a class have priority 0, unless your
  cluster sets a default class.
- Setting or changing the value restarts the datastore pods once.

## How these numbers were produced

Requests come from `helm template` of this chart with the values files named in
each row (plus `values-dataplane-gpu.yaml.example` for GPU), summing every
Deployment, StatefulSet and DaemonSet container times its replicas, and rounding
up. Node counts use the allocatable capacity and add-on footprint read from GKE
and AKS clusters on 2026-10-15, taking the larger of the two. Re-derive them
after changing defaults; `ntctl preflight` runs the same request-versus-allocatable
check against a live cluster.

## Related

- [DEPLOYMENT.md](../DEPLOYMENT.md) — install paths
- [docs/architecture.md](./architecture.md) — topology contract
- Managed store minimums are documented alongside production datastore guidance
  in the public NeuralTrust deployment docs.
