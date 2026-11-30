# Secrets

[`SECRETS.md`](../../SECRETS.md) documents the Secrets for operators. This page
covers how to change them.

## Pick the layer first

| Layer | Secret | Holds | Template |
|---|---|---|---|
| Shared | `platform-secrets` | credentials two or more services must agree on | `templates/shared-platform-secret.yaml` |
| Datastore | `postgresql-secrets`, `redis-secrets`, … | datastore connection identity | `templates/platform-secrets.yaml` |
| Per service | `<service>-secrets` | values with exactly one reader | the subchart's `secrets.yaml` |

`templates/platform-secrets.yaml` emits the datastore Secrets, not
`platform-secrets`.

## Generation modes

| Mode | Flag | Behaviour |
|---|---|---|
| Generate (default) | `global.autoGenerateSecrets: true` | the chart creates Secrets; `lookup` keeps existing values on upgrade |
| Pre-created | `global.preserveExistingSecrets: true` | the chart renders no Secret; the operator creates them |

Every `secretKeyRef` must resolve in both modes. Reference `platform-secrets`
only through `neuraltrust-platform.platformSecret.name`, which falls back to the
per-service Secret when the shared one is not in play.

## A credential two services share

Add a row to `platformSecret.registry` in `templates/_helpers.tpl`. Do not add a
second `resolveSecret` call in a subchart: two copies drift and fail with `401`.

```yaml
MY_SHARED_SECRET: {legacyName: foo-secrets, legacyKey: MY_SHARED_SECRET, generate: random, length: 64, requires: external trustgate}
```

| Field | Meaning |
|---|---|
| `legacyName`, `legacyKey` | where an upgrade adopts the live value from, so nothing rotates |
| `generate` | `random` (the chart owns it), `install` (fresh installs only), `adopt` (never generated) |
| `aliasOf` | emit another key's value under this name |
| `requires` | the install shapes that read the key, so an install carries only what it uses |

`generate: install` is for keys that encrypt data at rest: a new value on
upgrade would make existing ciphertext unreadable.

Consume it through the helper, and pass `skip` when the workload has `extraEnv`,
so an operator override wins and no env name is duplicated:

```gotemplate
{{- include "neuraltrust-platform.platformSecretEnv" (dict "ctx" . "keys" (dict "JWT_SECRET" "MY_SHARED_SECRET") "skip" .Values.extraEnv) | nindent 8 }}
```

`create-secrets.sh` parses these rows by their `KEY: {legacyName: …, legacyKey: …}`
shape. Keep the format, or update the parser with it.

## A credential with one reader

Keep it in the service's own Secret with `resolveSecret`, inside the guard
`autoGenerateSecrets` and not `preserveExistingSecrets`.

## What belongs in a Secret

- Only credentials. Hosts, ports, users, database names and IDs are plain `env`
  values. `postgresql-secrets` is the exception: its connection keys are an
  operator contract.
- A chart-owned Secret renders only when it has keys.
- `postgresql-secrets` stores one name per fact (`POSTGRES_*`). A service that
  reads other names gets them renamed where it consumes them
  (`neuraltrust-platform.postgresEnv`), never as extra stored copies, and never
  through `envFrom` of the whole Secret.
- Confirm a service actually reads a key before adding it.

`scripts/helm-render-tests/32-secret-shape.sh` fails on an empty Secret, a Secret
holding only configuration, or a reference nothing creates.

## Never

- Put a real secret value in any tracked file.
- `kubectl apply` the output of `helm template`. It renders as a fresh install,
  so it carries newly generated credentials and rotates them. Use `helm upgrade`.

A Secret change ships with its `SECRETS.md` entry and a render scenario covering
both `hybrid` and `external`.
