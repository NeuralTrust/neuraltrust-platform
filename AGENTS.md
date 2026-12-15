# Agent notes for this chart

This chart installs on customer clusters that we do not control. Before
changing it, read [docs/CONTRIBUTING.md](docs/CONTRIBUTING.md) and
[docs/contributing/compatibility.md](docs/contributing/compatibility.md).

## Autoscaling: never port SaaS scaling rules into the chart

Our SaaS deployments of a product are built from that product's own repository
(its `k8s/` Kustomize overlays), not from this chart. They can use cluster
add-ons that we install ourselves, such as KEDA `ScaledObject`s or HPAs that
read queue metrics. Customer clusters may not have those add-ons: no KEDA,
no custom or external metrics adapter, sometimes not even metrics-server.

When you sync a component from a product repository into this chart:

- **Do not add KEDA resources** (`keda.sh/*`, `ScaledObject`, `ScaledJob`,
  `TriggerAuthentication`) or anything else that needs a CRD the customer may
  not have.
- **Do not copy HPAs from the SaaS overlays.** Every workload renders as a
  plain `Deployment` with a fixed, configurable replica count, for example
  `trustlens.files.replicas`.
- If a customer needs autoscaling, add a standard `autoscaling/v2` HPA on
  CPU or memory behind a flag that is off by default, for example
  `<component>.autoscaling.enabled: false`. Document that it needs
  metrics-server. Never scale to zero by default.
- A comment in a product repository saying a workload "needs KEDA" or "KEDA
  owns the replicas" describes our SaaS deployment. It is not a requirement
  for this chart.

Example: the TrustLens files plane scales 0..N with KEDA in our SaaS
(`k8s/components/files-keda` in TrustLens). Here it is a fixed-replica
`Deployment` (`charts/trustlens/templates/files.yaml`). Scenario 59 in
`scripts/helm-render-tests/` asserts that the TrustLens Data Plane renders no
KEDA resource and no HPA.
