# Encryption at rest

The chart does not encrypt volumes itself. Encryption at rest comes from the
storage under them: the StorageClass for datastores that run in the cluster,
and the provider's own setting for managed ones. It needs no change in the
platform's services.

## Where prompts and responses are stored

| Mode | Store |
|---|---|
| Hybrid, `global.telemetry.raw: local` (default) | The data plane's PostgreSQL. This includes the remote data planes of a saas install: they do not send this content to the central ClickHouse |
| Hybrid, `global.telemetry.raw: remote` | The control plane's ClickHouse |
| External and saas | ClickHouse |
| Dedicated | The ClickHouse behind `global.clickstack.endpoint` |

Cover these stores first, then their backups, snapshots and exports. PostgreSQL
also holds configuration, and Redis holds caches and session state.

## Set the StorageClass

Set it before the first install:

```yaml
global:
  storageClass: "<encrypted-storage-class>"
```

Every volume the chart creates uses it. To give one component another class, set
its own key, which wins: `clickhouse.persistence.storageClass`,
`global.postgresql.persistence.storageClass`, `watchdog.persistence.storageClass`,
`infrastructure.redis.persistence.storageClass` or
`global.observability.collector.bufferPVC.storageClass`.

Whether a class encrypts depends on the platform:

| Platform | Without extra settings | Your own key |
|---|---|---|
| GKE | Encrypted with Google-managed keys | `disk-encryption-kms-key` ([guide](https://cloud.google.com/kubernetes-engine/docs/how-to/using-cmek)) |
| EKS | Not encrypted, unless the account has [EBS encryption by default](https://docs.aws.amazon.com/ebs/latest/userguide/encryption-by-default.html) on or the class sets `encrypted: "true"` | `encrypted: "true"` and `kmsKeyId` ([parameters](https://github.com/kubernetes-sigs/aws-ebs-csi-driver/blob/master/docs/parameters.md)) |
| AKS | Encrypted with Microsoft-managed keys | `diskEncryptionSetID` ([guide](https://learn.microsoft.com/en-us/azure/aks/azure-disk-customer-managed-keys)) |
| VMware, OpenShift on-premises, bare metal | Depends on the storage: ask its administrator | Depends on the storage |

For example, a GKE class that uses your own key:

```yaml
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: encrypted-rwo
provisioner: pd.csi.storage.gke.io
parameters:
  type: pd-balanced
  disk-encryption-kms-key: projects/<project>/locations/<region>/keyRings/<key-ring>/cryptoKeys/<key>
volumeBindingMode: WaitForFirstConsumer
allowVolumeExpansion: true
```

## Check an existing install

```bash
# The class each volume was created with
kubectl -n <namespace> get pvc \
  -o custom-columns=NAME:.metadata.name,CLASS:.spec.storageClassName,VOLUME:.spec.volumeName
# What that class asks for
kubectl get storageclass <class> -o yaml
```

A class shows what was requested. For audit evidence, also check the disk
itself in the cloud console or the storage system.

## Change an existing install

Kubernetes does not let a volume change its StorageClass. Moving to an encrypted
class means creating a new volume and copying the data into it. Take a backup
first, and plan for downtime.

Setting `global.storageClass` on a live install does not move ClickHouse,
PostgreSQL or the watchdog. `helm upgrade` and Flux keep the class each volume
has, and the notes printed after an upgrade name the ones that differ. Do not set
a different class in a component's own key: the upgrade fails.

### Argo CD

Argo CD renders the chart without reading the cluster, so it cannot keep the live
class by itself. This affects an install created before the chart passed
`global.storageClass` to these three components, if it sets the global key and
leaves any of their own keys empty. The sync then fails on an immutable field;
the pods and the data are not touched. Before upgrading, set:

```yaml
global:
  inheritStorageClass: false
```

Those volumes then keep the cluster default they were created with. Leave the
setting there for the life of the install.

## Managed datastores and backups

For managed PostgreSQL, Redis and ClickHouse, encryption at rest is a setting of
the service: check it with your provider. `global.postgresql.sslMode`,
`global.redis.tls` and `global.clickhouse.tls` cover data in transit, not at
rest.

`clickhouse.backup` writes to the bucket or container you give it. Turn on
encryption there.
