# Secrets Management Guide

How secrets are created, stored, and managed across the NeuralTrust Platform chart.

Most credentials are generated for you. A short list is not, and the chart fails
the install rather than starting a workload that cannot authenticate. Read
[Secrets you must create](#secrets-you-must-create) first; everything after it is
reference material.

## Secrets you must create

The chart never generates these. Create them in the release namespace **before**
`helm install`.

### Hybrid

| Secret | Keys | Needed when |
|---|---|---|
| `gcr-secret` | docker-registry credentials | Always, unless images are mirrored to a registry the nodes can already pull from |
| `agentgateway-config-sync` | `CONFIG_SYNC_TOKEN` (plus `CONFIG_SYNC_LKG_KEY` only when the chart generates no Secrets — see below) | `global.products.trustgate: true` |
| `trustguard-config-sync` | `CONFIG_SYNC_TOKEN` (plus `CONFIG_SYNC_LKG_KEY` only when the chart generates no Secrets — see below) | `global.products.trustguard: true` |
| `dataagent-enrolment-trustgate` | `ENROLMENT_TOKEN` | `global.products.trustgate: true` |
| `dataagent-enrolment-trustguard` | `ENROLMENT_TOKEN` | `global.products.trustguard: true` |
| `trustguard-firewall` | `FIREWALL_JWT` | `global.products.trustguard: true`, unless `global.firewall.deploy: true` runs the firewall in-cluster |
| `agentgateway-firewall` | `FIREWALL_JWT` | Optional: TrustGate smart-routing complexity scoring, via `agentgateway.firewall.existingSecret.name` |

Config-sync tokens and DataAgent enrolment JWTs are issued by the NeuralTrust
console, one pair per product. The console also shows a `FIREWALL_JWT` once when
it creates a hybrid TrustGuard or gateway: the product's own client for the
NeuralTrust-hosted firewall, which hybrid uses by default (see
[Firewall](#firewall)). A hybrid running only `global.products.dataPlane`
needs neither — red teaming deploys no DataAgent and no config-sync.

The names above are the ones [`values-required.yaml`](./values-required.yaml)
already points at. Copy-pasteable `kubectl create secret` commands are in
[README.md step 3](./README.md#3-create-the-operator-supplied-secrets).

### External

| Secret | Keys | Needed when |
|---|---|---|
| `gcr-secret` | docker-registry credentials | Same as hybrid |
| `onprem-superadmin` | `ONPREM_SUPERADMIN_EMAIL`, `ONPREM_SUPERADMIN_PASSWORD` | You want a bootstrap console administrator (recommended — there is no hosted console to log in from) |
| `trustguard-firewall` | `FIREWALL_JWT` | TrustGuard is on, unless `global.firewall.deploy: true` runs the firewall in-cluster. NeuralTrust issues this install's key on request and sends it over a secure channel |
| your own name | one key per managed datastore role | You would rather not write datastore passwords into a values file — see [Datastore credentials without values](#datastore-credentials-without-values) |

External needs no config-sync tokens and no enrolment JWTs; it runs its own
control planes and never deploys DataAgent. Ask NeuralTrust for the firewall
key before installing. Before going live, read
[`NEXT_PUBLIC_*` cannot be configured at runtime](#next_public_-cannot-be-configured-at-runtime)
— it affects the SCIM URLs a self-hosted console advertises to IdPs, and the fix
requires a recent app image.

### Central control plane (`deploymentMode: saas`)

A central control plane is an External install, so everything in the External
table applies unchanged. It creates no additional operator-supplied Secret — but
it is the one mode with a hard requirement on the **shared platform Secret**,
which carries five keys that let remote data planes enrol:

| Key | Used by |
|---|---|
| `ENROLMENT_INTROSPECTION_TOKEN` | DataCore — compares what DataBridge presents |
| `DATACORE_SERVICE_TOKEN` | DataBridge — alias of the above, must hold the **identical** value |
| `ENROLMENT_SIGNING_SECRET` | DataCore — signs enrolment tokens |
| `CONFIG_SYNC_SIGNING_SECRET` | DataCore — signs private-gateway install tokens; product control planes verify it as `CONFIG_SYNC_JWT_SECRET` |
| `TELEMETRY_JWT_PRIVATE_KEY_PEM` | DataCore — RS256 key for the OTLP tokens the ingest gateway verifies |

The chart generates all five by default and you create nothing. They become
yours to supply only when the platform Secret is taken out of play — by
`global.platformSecret.enabled: false`, an operator-owned
`global.platformSecret.existingSecret`, `global.preserveExistingSecrets: true`,
or `global.autoGenerateSecrets: false`. In saas mode that combination is
**rejected at render time** unless you supply all five yourself, so the mistake
surfaces during `helm upgrade` rather than on first traffic.

Two failure modes are worth knowing because neither points at the Secret:

- If `ENROLMENT_INTROSPECTION_TOKEN` and `DATACORE_SERVICE_TOKEN` drift apart,
  every agent connection returns 401 with nothing visibly wrong on either side.
- If `CONFIG_SYNC_SIGNING_SECRET` is missing, DataCore answers
  `POST /v1/admin/credentials` with HTTP 501 `"not implemented"` and the console
  private-gateway wizard fails *after* creating the gateway row.

Leave them to the chart: saas mode refuses `preserveExistingSecrets`, so
`create-secrets.sh` does not cover it. Remote data planes are ordinary hybrid
installs and need the hybrid Secrets above, with their tokens issued by **your**
console.

## Quick start

### Auto-generated secrets (default — recommended)

Everything not listed above is created for you, once, and never rotated:

```bash
helm upgrade --install neuraltrust-platform . --namespace neuraltrust --create-namespace
```

Which group a credential falls in decides what, if anything, you do with it:

| Group | What you do | Credentials |
|---|---|---|
| **A. Generated in the cluster** | Nothing, with any deploy tool: Helm, ArgoCD, Flux, ntctl | External, saas and dedicated installs, and hybrid installs that set `global.secrets.generator.enabled: true`: every service-to-service signing key, the encryption keys (`AUTH_SECRET_KEY`, `APP_ENCRYPTION_KEY`, `ADMIN_JWT_SECRET`, `SERVER_SECRET_KEY`), the PostgreSQL control-plane and service-role passwords the chart creates (its own instance, or `managedBootstrap` on yours), the in-cluster ClickHouse password, the collector token, the TrustGuard platform client secret, the TrustGate STS key, the config-sync CA and keypair, the self-signed ingress certificate, and in saas the certificates other clusters dial: the published config-sync listeners, the DataBridge southbound listener and the telemetry ingress. The AgentGateway machine-credential pair and the MCP OAuth signing key, in every mode |
| **B. Generated while rendering** | Nothing with `helm install` / `helm upgrade`. With ArgoCD, set `global.secrets.generator.enabled: true` (below), or pre-create them (`create-secrets.sh`) | Hybrid installs that leave the generator off, its default there, and any install that sets `global.secrets.generator.enabled: false` |
| **C. Yours** | Create them before installing | The console administrator, the NeuralTrust firewall key or console-issued firewall JWT, console-issued tokens, the passwords of a database you manage, a certificate from your own CA, the image pull Secret (see [Secrets you must create](#secrets-you-must-create)) |

**How group A works.** A `pre-install,pre-upgrade` hook Job (ArgoCD runs it as
PreSync on every sync) creates the values in the cluster, in `platform-secrets`
and, for certificates, `trustguard-configsync-tls`, `agentgateway-configsync-tls`
and `neuraltrust-ingress-tls`. The chart renders no generated value, so
`helm template` produces the same manifests every time and ArgoCD has nothing to
rotate. For each value the Job:

1. keeps what the Secret already holds once the Job manages it, and never
   replaces it;
2. else adopts the value the services read until now: first from
   `neuraltrust-generated` / `neuraltrust-generated-<name>-tls`, where charts 3.7
   to 3.9 wrote them, then from the Secrets the chart rendered before
   (`platform-secrets`, `postgresql-secrets`, `<service>-secrets`, …), so
   upgrading an existing install rotates nothing;
3. else generates it.

**Secrets the chart rendered before 3.7** carry the same names, and under ArgoCD
the Application tracks them. Before writing anything, the Job takes each one over:
it removes ArgoCD's tracking (the `argocd.argoproj.io/tracking-id` annotation and
the `app.kubernetes.io/instance` label) and adds
`argocd.argoproj.io/sync-options: Prune=false,Delete=false`, so the sync that stops
rendering it cannot prune it. Helm's labels and annotations stay, so a Helm
rollback can adopt it again. If a takeover is refused, the Job fails and the sync
stops before ArgoCD prunes anything. Every Secret the Job writes carries
`neuraltrust.ai/secrets-generator: managed`.

**Certificates other clusters dial** (saas: the published config-sync listeners,
`databridge-southbound-tls`, and `clickstack-ingest-gateway-tls` when the
telemetry ingress mints its own) are issued the same way, under the same names,
so `scripts/export-controlplane-ca.sh` hands out the same CA. Each carries
`neuraltrust.ai/tls-sans`, a digest of the names it covers: the Job keeps a
certificate while that digest matches, so remote data planes keep trusting it,
and issues a new one when the names change, which is what retargeting
`global.controlPlane.domain` relies on. A certificate an earlier chart rendered
carries the same digest and is adopted as it is. After a reissue, export the CA
again and hand it to every remote data plane.

**Hybrid installs** run the generator only with
`global.secrets.generator.enabled: true`, because its Job runs in the
control-plane app image, which a hybrid install does not otherwise pull: a
registry mirror must carry that image too. Under ArgoCD set it, and keep it set.
Left off, `helm template` mints the hybrid credentials anew on every hard refresh
(TrustGate's `SERVER_SECRET_KEY`, TrustGuard's `ADMIN_JWT_SECRET` and signing
keys, `DATA_PLANE_JWT_SECRET`, the config-sync cache keys). Helm itself reuses
the live values through `lookup`, so `helm upgrade` installs are safe either way.
The first sync with it on adopts the values in use, so nothing rotates.

**Dedicated installs** (`deploymentMode: dedicated`) are wired like a hybrid
data plane but run in a cluster that already runs their control plane, so
`auto` runs the generator for them as it does for external and saas: the
control-plane app image the Job uses is already available there. The
plane's own key credentials still come from the Secret named in
`global.platformSecret.existingSecret.name` and the config-sync
`existingSecret`; the generator only takes over what the chart would otherwise
mint while rendering. The Redis rule below applies to dedicated too. A release
that sets `global.secrets.generator.enabled: false` keeps render-time
generation, which is safe only when Helm applies it (`lookup` reuses the live
values).

With it on, the hybrid render reads nothing from the cluster, so two renders of
the same values are identical and an ArgoCD Application settles `Synced`:

- **`redis-secrets` takes `REDIS_PASSWORD` from `global.redis.password` only.**
  A password only the live Secret holds (set by hand, or kept from an earlier
  render) is no longer read back. Move it to a Secret you manage and name it in
  `global.redis.existingSecret.name`, or set `global.redis.password`. The
  generator Job checks for one before the upgrade and stops, naming this fix,
  rather than let the render replace it with an empty one. The passwordless
  in-cluster Redis, the default, needs nothing.
- **The DataAgent renders from values.** An enrolment token in values, or a
  Secret named in `enrolment.existingSecret.name`, is enough. With
  `preserveExistingSecrets` the chart trusts that you created the Secrets it
  names (as `create-secrets.sh` does) instead of looking them up, so `helm
  template` no longer drops the DataAgent there.

**A `platform-secrets` you supply** is never written: one with ownerReferences
(External Secrets), one annotated `neuraltrust.ai/secrets-generator: external`,
or one named in `global.platformSecret.existingSecret.name`. The Job only checks
that it holds every key the install needs, and fails naming the missing ones.

`neuraltrust-generated` and `neuraltrust-generated-<name>-tls`, on installs that
ran 3.7 to 3.9, stay in place and nothing reads them. Delete them once the
upgrade has synced, unless you may still roll back to a 3.7 to 3.9 revision: a
rollback runs no hook, so that revision would start without them.

A value you pin in values (`global.platformSecret.values.<KEY>`, a per-service
`password`, `global.postgresql.password`, `clickhouse.auth.password`) always wins,
and an `existingSecret` you name keeps that credential yours. The generated
Secrets carry no release labels and no owner, so neither Helm nor ArgoCD
overwrites, prunes or deletes them: `helm uninstall` leaves them, and a reinstall
reuses them. The in-cluster PostgreSQL brings every role's password in line with
those Secrets each time it starts, so an install whose passwords drifted (for
example one that ran under ArgoCD before this) heals on its next start.

`global.secrets.generator.enabled` decides who gets it:

| Value | Behaviour |
|---|---|
| `auto` (default) | On for a new install and for every `helm template` render (ArgoCD, Flux). Off for a `helm upgrade` of a release deployed before the generator existed, which keeps generating while rendering exactly as before: Helm's `lookup` reuses its live values, so it never rotated |
| `true` | On, including for that existing release: the first upgrade adopts its live values and takes `platform-secrets` over |
| `false` | Off: every credential is generated while rendering (group B behaviour) |

A platform already deployed with Helm therefore keeps working unchanged after the
upgrade. Set `true` to move it over, which is worth doing before you move that
install to ArgoCD or Flux.

> **Without hooks.** `helm install --no-hooks` (or any tool that drops Helm hooks)
> never runs the Job, and the workloads then fail with `CreateContainerConfigError`
> on the missing `platform-secrets` instead of starting without credentials.
> Run the install with hooks, or opt out and pre-create the Secrets.

> **Rolling back to a chart without the generator** renders the per-service
> Secrets again from `lookup`, which no longer finds the values the generator now
> holds. Copy them back first, or pin them in values, before such a rollback.
> Under ArgoCD, rolling back renders `platform-secrets` with new values, as every
> render did before 3.7.

**Override a specific secret:**

```yaml
agentgateway:
  secrets:
    serverSecretKey: "my-explicit-key"
```

### Pre-create secrets with the script

`create-secrets.sh` creates, or prints, every Secret an install reads when the
chart does not create its own (`preserveExistingSecrets: true`): the way to keep
every credential in a vault, and the stable way to install group B credentials
with ArgoCD or Flux, which render with `helm template` and so cannot reuse a value
generated while rendering. External installs need it only for a vault: group A is
already stable under any deploy tool. It renders the chart with your values to find
exactly which Secrets and keys your workloads read, and generates each value the
chart would have generated: passwords, signing keys, TLS material, connection
strings.

```bash
# Review, or load into a vault: Secret manifests, or {"secret": {"KEY": "value"}}
./create-secrets.sh print -f my-values.yaml > secrets.yaml
./create-secrets.sh print -f my-values.yaml -o json

# Create them in the cluster: missing Secrets and keys only, never an existing value
./create-secrets.sh apply -f my-values.yaml --namespace neuraltrust

# A value only you know, or your own instead of a generated one; @path reads a file
./create-secrets.sh apply -f my-values.yaml \
  --secret onprem-superadmin/ONPREM_SUPERADMIN_EMAIL=admin@example.com \
  --secret onprem-superadmin/ONPREM_SUPERADMIN_PASSWORD=@admin-password.txt
```

Then install with:

```yaml
global:
  autoGenerateSecrets: false
  preserveExistingSecrets: true
```

- Pass the values files and `--set` flags you install with, and the same
  namespace: the config-sync certificates are issued for services in it.
- Values only you can supply print as `REPLACE_ME`, are left out by `apply`, and
  are listed at the end: the console administrator, the NeuralTrust firewall key,
  console-issued tokens, the passwords of a database you manage. Optional
  integrations (OpenAI, Google, Resend) are listed, not emitted.
- Credentials two services share come from the same registry as
  `platform-secrets`, so pairs that must match, such as
  `ENROLMENT_INTROSPECTION_TOKEN` and `DATACORE_SERVICE_TOKEN`, do.
- Secrets that the chart's hook Jobs mint in the cluster (the AgentGateway
  machine-credential pair, the MCP OAuth signing key) are left to the hook. Image
  pull Secrets are yours.
- The chart must render with your values and `preserveExistingSecrets: true`, or
  the script prints the chart's error. In hybrid that needs
  `global.postgresql.existingSecret.name` set, because the DataAgent readiness
  check otherwise reads the cluster. saas mode refuses the flag.
- It renders the chart next to it by default; `--chart oci://… --version X`
  renders a published one. Needs bash 3.2 or later, helm 3.10 or later, yq v4
  ([mikefarah/yq](https://github.com/mikefarah/yq)), openssl, and kubectl for
  `apply`. Runs on macOS, Linux, and Windows (Git Bash or WSL).
- `./create-secrets.sh --help` lists every option.

### Pre-existing secrets (external management)

For Vault, Sealed Secrets, or External Secrets Operator:

```yaml
global:
  autoGenerateSecrets: false
  preserveExistingSecrets: true   # Helm will NOT create or update secrets
```

All required secrets must exist in the namespace before deployment. In this mode
the chart generates nothing, so credentials it would otherwise create for you
become your responsibility — including `CONFIG_SYNC_LKG_KEY` alongside
`CONFIG_SYNC_TOKEN` in each `configSync.existingSecret`. The data planes refuse
to start without it.

## Secret reference

### Data Plane

| Kubernetes Secret | Key | Required | Description |
|---|---|---|---|
| `data-plane-jwt-secret` | `DATA_PLANE_JWT_SECRET` | Auto-generated | JWT for Data Plane API auth. Rendered when data-plane-api is opted in (`global.products.dataPlane: true`), and in external and saas whatever that flag says, because the control plane reads it on the legacy Secret path |
| `data-plane-jwt-secret` | `REDIS_URL` | Only with data-plane-api opted in and a Redis password | Evaluation-progress cache. Composed from `data-plane-api.dataPlane.components.api.redis.*`, then `global.redis`. Stored here only when the URL carries a password; without one (the in-cluster default, or a token login) it is configuration and data-plane-api gets it as a plain value. Pre-provisioned/`preserveExistingSecrets` setups set this key themselves. |
| `openai-secrets` | `OPENAI_API_KEY` | No | OpenAI API key |
| `resend-secrets` | `RESEND_API_KEY` | No | Resend email API key |

### Control Plane (external mode only)

These Secrets apply when `global.deploymentMode: external` renders
control-plane-api/app. Hybrid keeps the console on the hosted control plane.

Optional bootstrap admin for control-plane-app (external only). Prefer a
pre-created Secret via `global.superadmin.existingSecret.name` (keys default
to `ONPREM_SUPERADMIN_EMAIL` / `ONPREM_SUPERADMIN_PASSWORD`). Inline
`global.superadmin.email` + `password` still works when both are set, but
those values enter Helm release history — prefer `existingSecret` and rotate
after first login when possible. Empty defaults leave the feature off.

| Kubernetes Secret | Key | Required | Description |
|---|---|---|---|
| `<your-name>` (caller-controlled) | `ONPREM_SUPERADMIN_EMAIL` / `ONPREM_SUPERADMIN_PASSWORD` (override via `emailKey` / `passwordKey`) | Only when `global.superadmin.existingSecret.name` is set | Bootstrap admin for control-plane-app. Chart does not create this Secret. |
| `control-plane-secrets` | `CONTROL_PLANE_JWT_SECRET` | Auto-generated | JWT for Control Plane API auth |
| `control-plane-secrets` | `CONTROL_PLANE_TOKEN_SIGNING_KEY` | Only when token signing is on ([how it is decided](#control-plane-token-signing)) | Dedicated key for control-plane-api tokens that carry `iss`/`aud`/`exp`. Auto-generated, at least 32 bytes, and never equal to `CONTROL_PLANE_JWT_SECRET`. Read here only when `platform-secrets` is out of play. Readers reference it `optional`: without it, every service keeps the legacy token format |
| `control-plane-secrets` | `FIREWALL_JWT_SECRET` | No | JWT for firewall service |
| `control-plane-secrets` | `FIREWALL_API_URL` | No | Firewall base URL for the app. Written only when `controlPlane.secrets.firewallApiUrl` is set (a value already in the live Secret is kept); the chart does not derive it |
| `control-plane-secrets` | `OPENAI_API_KEY` | No | OpenAI API key; written only when `controlPlane.secrets.openaiApiKey` is set (a value already in the live Secret is kept) |
| `control-plane-secrets` | `ONPREM_SUPERADMIN_EMAIL` | No | Bootstrap admin address; only when `global.superadmin.email`/`password` are set inline |
| `control-plane-secrets` | `ONPREM_SUPERADMIN_PASSWORD` | No | Bootstrap admin password; referenced via `secretKeyRef`, never a plain env value |
| `control-plane-secrets` | `SMTP_PASSWORD` | No | SMTP password, only with `global.email.provider: smtp`; injected as `SMTP_PASS`, the name the app reads |
| `control-plane-secrets` | `SES_ACCESS_KEY_ID` | No | Static SES key, only with `global.email.provider: ses`; omit to use the pod IAM role |
| `control-plane-secrets` | `SES_SECRET_ACCESS_KEY` | No | Static SES secret, only with `global.email.provider: ses`; omit to use the pod IAM role |
| `control-plane-secrets` | `resend-api-key` | No | Resend API key (`global.email.resend.apiKey`, or the legacy `controlPlane.secrets.resendApiKey`), injected as `RESEND_API_KEY`; written only when set. With `global.email.existingSecret`, the app reads `RESEND_API_KEY` from that Secret instead |
| `control-plane-secrets` | `resend-alert-sender` | No | Legacy "from" address, written only when set; superseded by `global.email.from` |
| `control-plane-secrets` | `resend-reply-to` | No | Legacy Reply-To, written only when set; superseded by `global.email.replyTo` |

### Login CAPTCHA (`TURNSTILE_SECRET_KEY`) — optional

`control-plane-app` can put a Cloudflare Turnstile challenge in front of the login
form after three failed attempts in a 30-minute window. The whole path is gated on
the build-time `NEXT_PUBLIC_TURNSTILE_SITE_KEY`: with no site key in the image the
widget never renders, the verification route is never called, and
`TURNSTILE_SECRET_KEY` is never read. The chart sets neither key, and the
server-side brute-force lock applies either way.

If your image was built with a site key and you want the challenge to work, supply
the matching secret through the app's `extraEnv` (from your own Secret — do not
inline the value). The pod needs egress to `challenges.cloudflare.com`:

```yaml
control-plane-app:
  controlPlane:
    components:
      app:
        extraEnv:
          - name: TURNSTILE_SECRET_KEY
            valueFrom:
              secretKeyRef: { name: my-turnstile-secret, key: TURNSTILE_SECRET_KEY }
```

### `NEXT_PUBLIC_*` cannot be configured at runtime

`control-plane-app` is a Next.js build. Every `NEXT_PUBLIC_*` variable is inlined into
the JavaScript bundle when the image is built, so setting one as pod env — including
through `extraEnv` — has **no effect**. The chart deliberately sets none of them.

**Nothing you deploy needs to set one.** This used to be a live problem: server-side
paths read `NEXT_PUBLIC_APP_URL` and fell back to the SaaS default
`https://app.neuraltrust.ai`, so a self-hosted install advertised the wrong host in
the SCIM **tenant URL** and in the `meta.location` of SCIM **user** resources, which
IdPs follow back. Since that variable was never accepted as a Dockerfile build
argument, there was no way to configure it correctly either.

Both now resolve at runtime — request headers first (so a custom domain is reflected
back), then `APP_URL`, which this chart already sets from `global.domain`.
**Requires an app image built from `main` at or after 31 Aug 2026**; on an older
image those URLs still carry the SaaS host, and rebuilding is the only remedy.

SCIM **group** provisioning is a separate matter: the `/scim/v2/Groups` endpoints are
not present on `main` yet, so an IdP configured to push directory groups will not find
them regardless of image date. They arrive in a later release, and this note will say
so when they do.

Everything else was already safe and is unchanged: the SSO/OIDC/Azure setup screens
and the SCIM setup guide derive the origin from the browser, and invite links, magic
links and server-side SSO callbacks use the runtime `APP_URL` / `NEXTAUTH_URL`
(override with `control-plane-app.controlPlane.components.app.config.appUrl`).

The general rule at the top of this section still holds for every other
`NEXT_PUBLIC_*` variable, so it is worth keeping in mind before trying to configure
one through `extraEnv`.

### Outbound email

`control-plane-app` is the only sender. It builds one transport, chosen by
`global.email.provider` (`resend` | `ses` | `smtp`), and a misconfigured provider
fails at render time rather than silently dropping mail.

| Provider | Required | Optional |
|---|---|---|
| `resend` | `resend.apiKey` | — |
| `ses` | `ses.region` | `ses.accessKeyId` + `ses.secretAccessKey` (omit both for IRSA) |
| `smtp` | `smtp.host`, `smtp.port` | `smtp.secure`, `smtp.user` + `smtp.password` |

Two things to know:

- **Addresses are not secrets.** `global.email.from` and `replyTo` ship in every
  message header, so they render as plain Deployment env (`SENDER` /
  `AUTH_EMAIL_FROM`, `REPLY_TO_EMAIL` / `AUTH_EMAIL_REPLY_TO`). Only credentials
  go through a Secret. When neither is set in values the chart falls back to the
  legacy `resend-alert-sender` / `resend-reply-to` keys, so installs that
  pre-created `control-plane-secrets` keep working.
- **Static SES keys are cluster-wide.** Setting `ses.accessKeyId` injects
  `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`, which override the AWS SDK
  credential chain for *every* AWS call in the pod — including Postgres IAM auth.
  Prefer IRSA and leave both empty.

`RESEND_API_KEY` is emitted for every provider because the legacy password-reset
and invite senders are Resend-only and read it directly, independent of
`AUTH_EMAIL_PROVIDER`.

Point `global.email.existingSecret.name` at your own Secret to keep credentials
out of Helm release history; the `*Key` fields there map your key names onto the
chart's. Inline credentials and `existingSecret` are mutually exclusive.

**`extraEnv` wins.** Before `global.email` existed, the only way to select a
provider was `controlPlane.components.app.extraEnv`. The chart skips any email
env name already present there, so those overlays upgrade unchanged. This matters
beyond precedence: two entries with the same `name` make the API server reject
the Deployment patch (`the order in patch list ... doesn't match
$setElementOrder`), which fails the whole release. Migrate to `global.email.*`
when convenient — it is validated at render time, `extraEnv` is not.

### PostgreSQL

> **Ownership.** Both the `control-plane-postgresql` Deployment/PVC/Service and the `postgresql-secrets` Secret are owned by the umbrella chart (`templates/postgresql/` — mirroring `templates/redis/`). The Kubernetes names, PVC identity, and the gating switch `global.postgresql.deploy` are stable so live clusters upgrade in place. `postgresql-secrets` is generated by `templates/platform-secrets.yaml` on the default auto-generate path and by `templates/postgresql/secrets.yaml` on the `autoGenerateSecrets: false` fallback path; the two are mutually exclusive by construction so the Secret is never rendered twice.

| Kubernetes Secret | Key | Required | Description |
|---|---|---|---|
| `postgresql-secrets` | `POSTGRES_HOST` | Yes (if pre-generating) | Database hostname |
| `postgresql-secrets` | `POSTGRES_PORT` | Yes (if pre-generating) | Database port |
| `postgresql-secrets` | `POSTGRES_USER` | Yes (if pre-generating) | Database username |
| `postgresql-secrets` | `POSTGRES_PASSWORD` | Auto-generated (password mode) | Database password. Empty when `controlPlane.components.postgresql.authMode: iam`. |
| `postgresql-secrets` | `POSTGRES_DB` | Yes (if pre-generating) | Database name |
| `postgresql-secrets` | `POSTGRES_SSLMODE` | No | `sslmode` for the connection. Referenced optionally everywhere, so omitting it falls back to each service's own libpq default rather than blocking a pod. |
| `postgresql-secrets` | `POSTGRES_LOGIN` | No | `default`, `aws` (RDS IAM), `azure` (Entra ID) or `gcp` (Cloud SQL / AlloyDB IAM). The token-auth switch TrustGate, TrustGuard and DataAgent read; with a token login they reject a `POSTGRES_SSLMODE` weaker than `require` at boot. Under `gcp` the control-plane API and app are handed `POSTGRES_LOGIN=gcp` directly, which outranks the two keys below. |
| `postgresql-secrets` | `POSTGRES_AUTH_MODE` | No | `password` (default), `iam`, or `gcp` under GCP IAM. `iam` only with `global.postgresql.deploy: false`: the chart's own PostgreSQL has no token login, so `authMode: iam` is ignored there and all three switches stay on password. Read by the Next.js app (`lib/db/postgresConfig.ts`). |
| `postgresql-secrets` | `POSTGRES_CONNECTION_TYPE` | No | `postgres` (password), `aurora` (IAM), or `gcp` under GCP IAM. Read by the Python API (`src/database.py`). `gcp` is not a value either legacy switch accepts, so an image that predates GCP support stops at boot instead of trying a password against a passwordless role. |
| `postgresql-secrets` | `POSTGRES_PRISMA_URL` | Yes in external | Prisma-compatible URL, carrying `connection_limit`. Password-less when `authMode: iam` (init-db mints a token at migrate time). Not rendered in hybrid, which has no Prisma reader, nor when `global.postgresql.passwordSecret` owns the password — the app then builds the URL itself. `SENSIBLE_PG_DSN` is no longer written: hybrid readers build connections from the discrete `POSTGRES_*` / `DB_*` parts. |

> **Pre-generating `postgresql-secrets` with a DataAgent on the Postgres store.**
> `POSTGRES_HOST`, `POSTGRES_PORT`, `POSTGRES_USER` and `POSTGRES_DB` are referenced
> as **required** by DataAgent, deliberately: it cannot work without a database, so a
> missing key stops the pod rather than letting it start misconfigured. The cost is
> that the reason is only visible as `CreateContainerConfigError` in
> `kubectl describe pod`, so check those four first if a DataAgent will not start
> against an operator-owned Secret. `POSTGRES_SSLMODE` and `POSTGRES_PASSWORD` are
> optional references and their absence is safe — password is expected to be empty
> under IAM auth.

#### Datastore credentials without values

External mode gives each service its own database and its own migrations, so their
passwords differ and none of them can inherit from a single global value. Writing
them into a values file is the default but not the only option: name a Secret you
created under `<service>.database.existingSecret` (or `.redis.existingSecret`) and
the chart leaves that key out of the Secret it renders, injecting the variable at
each Deployment with a `secretKeyRef` to yours instead. Nothing then reaches the
values file or Helm release history. An inline `password` alongside the hook is
rejected at render, since only one of the two can win.

| Values path | Variable | Key defaults to |
|---|---|---|
| `agentgateway.database.existingSecret` | `DB_PASSWORD` | `DB_PASSWORD` |
| `agentgateway.redis.existingSecret` | `REDIS_PASSWORD` | `REDIS_PASSWORD` |
| `trustguard.database.existingSecret` | `DB_PASSWORD` | `DB_PASSWORD` |
| `trustguard.redis.existingSecret` | `REDIS_PASSWORD` | `REDIS_PASSWORD` |
| `global.redis.existingSecret` (firewall; in external and saas also TrustGate and TrustGuard when they name no Secret of their own, optionally, so a Redis without auth needs no key) | `REDIS_PASSWORD` | `REDIS_PASSWORD` (`keys.password`) |
| `alertengine.database.existingSecret` | `DB_PASSWORD` | `DB_PASSWORD` |
| `datacore.database.existingSecret` | `POSTGRES_PASSWORD` | `POSTGRES_PASSWORD` |
| `data-plane-api.dataPlane.components.api.redis.existingSecret` | `REDIS_URL` | `REDIS_URL` |
| `global.postgresql.passwordSecret` | `POSTGRES_PASSWORD` | `POSTGRES_PASSWORD` |

Because `key` is configurable, one Secret can serve every role — five database
passwords under five keys, and a cache Secret holding both `REDIS_PASSWORD` for
the gateways and the assembled `REDIS_URL` that data-plane-api reads instead of a
password. `values-managed-datastores.yaml.example` shows that layout.

The last row is the control-plane `neuraltrust` role, and it works differently
enough to be worth spelling out. It is not a key inside one service's Secret but
the credential three workloads share, so setting it makes the chart omit
`POSTGRES_PASSWORD` **and** the composed `POSTGRES_PRISMA_URL` from
`postgresql-secrets` — every other key is still written — and point
`control-plane-app` (both containers), `control-plane-api` and `data-plane-api`
at your Secret. `control-plane-app` then assembles its own connection URL from
the `POSTGRES_*` parts, which needs an image carrying
`scripts/postgres-password-url.mjs` for the migration step. Available in both
external and hybrid once TrustGate / TrustGuard / DataAgent images fall back to
discrete parts (RUN-1086, RUN-1093). Rendering fails if you combine it with an
inline `password` — `global.postgresql.password` or the `control-plane-api`
overlay — or with `existingSecret`, or while the chart runs its own PostgreSQL
(which is initialised from that key).

Two details make the redirection airtight rather than merely intended. The
connection-string environment entries are **not rendered at all** in this mode:
a `POSTGRES_PRISMA_URL` left behind in a preserved or hand-written Secret would
otherwise outrank the credential you just named, and survive a rotation without
raising anything. And the reference to your Secret is **required**, unlike the
chart's own — a typo in `key` stops the pod with `CreateContainerConfigError`
rather than building a password-less connection that fails later as a generic
authentication error.

Do not confuse it with `global.postgresql.existingSecret`, which hands the chart
a whole Secret to inject as-is and leaves you hand-writing all eleven of its
keys, connection strings included — usually the worse trade.

IAM auth stays outside this mechanism entirely: there is no static password to
point at, so the hooks are ignored when `iamAuth: true`, and
`global.postgresql.passwordSecret` is likewise ignored under
`global.postgresql.authMode: iam` rather than rejected.

In hybrid every workload connects as the one shared role, so the per-service
hooks are inert there and `global.postgresql.passwordSecret` is the whole story:
the chart writes every other connection key and each workload, DataAgent
included, reads the password from your Secret. `values-hybrid.yaml.example`
shows it. `global.postgresql.existingSecret` still works when you would rather
hand over a whole Secret, at the cost of writing its keys yourself and mapping
them for data-plane-api.

#### Naming the Secrets you create

The examples, and `ntctl`, use one name per datastore, so the same Secret
works whichever install path created it:

| Secret | Holds | Referenced from |
|---|---|---|
| `external-postgresql` | The PostgreSQL password: `POSTGRES_PASSWORD` in hybrid; one key per role in external (`CONTROL_PLANE`, `AGENTGATEWAY`, `TRUSTGUARD`, `ALERTENGINE`, `DATACORE`) | `global.postgresql.passwordSecret`; also `<service>.database.existingSecret` in external |
| `external-redis` | `REDIS_HOST`, `REDIS_PORT`, `REDIS_USERNAME`, `REDIS_PASSWORD`, `REDIS_TLS`; plus `REDIS_URL` in external, for data-plane-api | `global.redis.existingSecret` in hybrid; `<service>.redis.existingSecret` in external |

The names are a convention, not a requirement: the chart reads whatever name
the values give.

#### One canonical name per fact

The Secret stores **one** name for each fact. Services that spell a fact differently
are renamed at their own Deployment through the `neuraltrust-platform.postgresEnv`
helper, so the manifest shows which variables a pod actually reads:

| Stored key | Renamed to | Read by |
|---|---|---|
| `POSTGRES_HOST` / `_PORT` / `_USER` / `_PASSWORD` | `DB_HOST` / `DB_PORT` / `DB_USER` / `DB_PASSWORD` | TrustGate, TrustGuard |
| `POSTGRES_DB` | `DB_NAME` | TrustGate, TrustGuard |
| `POSTGRES_DB` | `POSTGRES_DATABASE` | control-plane-app, control-plane-api, DataCore, data-plane-api |
| `POSTGRES_SSLMODE` | `DB_SSL_MODE` | TrustGate, TrustGuard |
| `POSTGRES_HOST` / `_PORT` / `_USER` / `_PASSWORD` / `_DB` / `_SSLMODE` | (same names) | DataAgent (`lib/pq`) — hybrid; builds its own keyword DSN (RUN-1093) |
| `POSTGRES_PRISMA_URL` | `DATABASE_URL` | control-plane-app (Prisma) — external only |

DataAgent must not receive the Prisma URL: its `connection_limit` parameter is not a
`lib/pq` connection option, so `lib/pq` forwards it to the server as a runtime
setting and every query fails with `42704`. The chart therefore injects the discrete
`POSTGRES_*` parts instead of any composed DSN.

Earlier revisions also stored `DB_*` copies of the first four rows plus
`DATABASE_URL`, `SENSIBLE_PG_DSN`, `DATABASE_AUTH_MODE` and `DATABASE_IAM_AUTH`.
Those keys had either a single reader or none, and every consumer had to take the
whole Secret through `envFrom` to get the few it used. They are no longer written.
Keys left over in an existing Secret are harmless — nothing references them — and
are removed on the next upgrade that rewrites the Secret.

> **IAM auth for Control-Plane Postgres.** Setting
> `control-plane-api.controlPlane.components.postgresql.authMode: iam`
> (and/or `global.postgresql.authMode: iam`) makes the chart emit a password-less
> `POSTGRES_PRISMA_URL` (external only), sets the three per-runtime switches
> (`POSTGRES_LOGIN`, `POSTGRES_AUTH_MODE`, `POSTGRES_CONNECTION_TYPE`), and stops
> generating `POSTGRES_PASSWORD`.
> Set `awsRegion` (or `global.postgresql.awsRegion`) so Deployments get
> `AWS_REGION` for token minting. Requirements:
> - IRSA on the shared `control-plane` ServiceAccount (`rds-db:connect` for the
>   IAM DB user).
> - **control-plane-api** image with Aurora IAM support (`POSTGRES_CONNECTION_TYPE=aurora`).
> - **control-plane-app** image **v1.93.0+** (`POSTGRES_AUTH_MODE=iam` +
>   `scripts/postgres-iam-url.mjs` for Prisma migrate in the init container).
> Until those images are in use, leave `authMode: password` (default). IAM is
> ignored for the bundled in-cluster PostgreSQL — it always uses a password.

> **data-plane-api under RDS IAM.** With `global.postgresql.authMode: iam` on AWS
> (no `global.azureIdentity` or `global.gcpIdentity`), data-plane-api and its
> `postgres-migrations` initContainer log in with an RDS IAM token:
> `POSTGRES_LOGIN=aws`, `AWS_REGION` from `global.postgresql.awsRegion`, and no
> `POSTGRES_PASSWORD` reference. Its TLS mode follows `global.postgresql.sslMode`
> (`require` when unset) unless
> `data-plane-api.dataPlane.components.api.database.postgresql.sslMode` is set.
> Requirements:
> - data-plane-api image **v1.60.0+**; older images reject `POSTGRES_LOGIN=aws` at boot.
> - The `data-plane` ServiceAccount takes its IAM role from `global.irsa`
>   (`roleArn` with `applyGlobally: true`) or from
>   `data-plane-api.dataPlane.serviceAccount.annotations`
>   (`eks.amazonaws.com/role-arn`). The role needs `rds-db:connect` on
>   `arn:aws:rds-db:<region>:<account-id>:dbuser:<db-resource-id>/<db-user>`,
>   where `<db-user>` is `global.postgresql.user` and has been granted `rds_iam`.
> - Evaluation Jobs, when `k8sJobs` is enabled, run under the same `data-plane`
>   ServiceAccount and inherit the login and region, so they need nothing more.
>
> Under Entra ID (`global.azureIdentity`) and GCP IAM (`global.gcpIdentity`)
> data-plane-api follows the same rules, with `POSTGRES_AUTH_MODE=azure_ad` or
> `POSTGRES_LOGIN=gcp` as the switch.
>
> Pointing `api.database.postgresql.existingSecret` at a Secret of your own keeps
> data-plane-api on that Secret's password, whatever `authMode` says.
>
> **Certificate verification.** data-plane-api's PostgreSQL client (asyncpg)
> verifies a server only against a mounted CA bundle, never the system store, and
> refuses to connect when `verify-ca` / `verify-full` has no CA to check against.
> An inherited `verify-ca` / `verify-full` is therefore lowered to `require`
> (encrypted, not verified) for data-plane-api unless `global.customCaCert`
> mounts the server's CA, which the chart passes as `PGSSLROOTCERT`. An explicit
> `api.database.postgresql.sslMode` is used as written.

### Infrastructure

External and saas modes only — hybrid deploys no ClickHouse.

| Kubernetes Secret | Key | Required | Description |
|---|---|---|---|
| `clickhouse` | `admin-password` | Auto-generated | ClickHouse admin password. Shared: DataCore, AlertEngine, the ClickStack collector, and `data-plane-api` all read it rather than keeping their own copy. |

> **`global.customCaCert`.** Mounts a corporate CA bundle for HTTP/TLS egress (LLM APIs, etc.), trusted besides the public roots; evaluation Jobs trust only this bundle. With `k8sJobs.enabled`, data-plane-api mounts the same Secret into its evaluation Jobs, so the Secret must also exist in the Jobs namespace.

### Firewall

The in-cluster NeuralTrust decision worker uses the existing Firewall
`JWT_SECRET`. It needs no additional Secret. For a hosted decision model using
an API key, create a separate Secret and set
`firewall.firewall.gateway.decision.apiKeyExistingSecret.name`. Its key defaults
to `DECISION_SERVICE_API_KEY`. Only the gateway reads it. Microsoft also supports
Entra ID. See [Firewall decision models](docs/firewall-decision.md).

**NeuralTrust-hosted firewall** (the default in every mode). TrustGuard reads `FIREWALL_JWT`, a per-install
OAuth client that carries the firewall URL, from
`trustguard.firewall.jwtExistingSecret.{name,key}` or the inline
`trustguard.firewall.jwt` (stored in `trustguard-secrets`). No firewall signing
key reaches the install and no `firewall-secrets` is created. TrustGate takes its
own token the same way under `agentgateway.firewall`. In hybrid
app.neuraltrust.ai issues both; for external and saas, NeuralTrust issues the
key before the install and sends it over a secure channel.

**In-cluster firewall.** Created when this release deploys the firewall:
TrustGuard is selected and `global.firewall.deploy: true`:

| Kubernetes Secret | Key | Required | Description |
|---|---|---|---|
| `firewall-secrets` | `JWT_SECRET` | Yes | Shared with services calling the firewall |

TrustGuard and TrustGate sign their own short-lived tokens with it. If you call the
in-cluster firewall with a token you sign yourself (HS256), give it an `exp` claim:
the firewall answers 403 to a token with neither an `exp` nor a `team_id`.

In external mode the Control Plane validates firewall tokens, so
`control-plane-api.controlPlane.secrets.firewallJwtSecret` (`FIREWALL_JWT_SECRET`)
must match `firewall-secrets` `JWT_SECRET`. The app's `FIREWALL_API_URL` is read
from `control-plane-secrets/FIREWALL_API_URL`, which carries exactly
`control-plane-api.controlPlane.secrets.firewallApiUrl` — the chart does not
derive it, so set it when the app should reach the firewall.

**External firewall (`global.firewall.deploy: false`).** Nothing in the release
verifies the firewall JWT, so no `firewall-secrets` is created and nothing
generates a key. TrustGuard (`NEURAL_TRUST_FIREWALL_SECRET_KEY`) and TrustGate
(`FIREWALL_SECRET_KEY`) sign with the external firewall's `JWT_SECRET`, read from
`global.firewall.existingSecret.{name,key}` — a Secret you create in the release
namespace — or, when that is unset, from `global.platformSecret.existingSecret`.
The render fails if neither is set. A `trustguard.firewall.jwt` set alongside is
ignored, so prompts stay on the firewall you run.

### Docker registry

| Kubernetes Secret | Type | Required | Description |
|---|---|---|---|
| `gcr-secret` | `docker-registry` | Yes | Credentials for NeuralTrust container images, built from the registry key NeuralTrust sends you. Create it with `./create-image-pull-secret.sh --namespace <ns>`; the chart never generates it. Mirroring images to your own registry? Either name that registry's pull Secret `gcr-secret` too, or set `global.imagePullSecrets: ["my-registry"]` — every workload resolves its own key, then that list, then `gcr-secret`, so the one entry covers the whole release. A `"none"` element suppresses pull secrets entirely, for clusters pulling via IAM / Workload Identity. |

## Secret reference in values

A per-service credential path takes a **scalar**. It is an operator pin: set it
and the chart stores that value instead of generating one.

```yaml
data-plane-api:
  dataPlane:
    secrets:
      dataPlaneJWTSecret: "your-secret-value"
```

To keep the credential out of values entirely, point the chart at a Secret you
own instead of pinning a value — use the `*SecretName` key next to it, or
`global.platformSecret.existingSecret` for the shared Secret as a whole.

```yaml
data-plane-api:
  dataPlane:
    secrets:
      dataPlaneJWTSecretName: "data-plane-jwt-secret"
```

> A `{secretName, secretKey}` map in place of the scalar is **not** supported.
> The shared Secret discards non-scalar shapes as "not pinned", so a map is
> silently ignored and the chart generates a value instead. Earlier revisions of
> this document recommended that form; it never applied to the shared Secret and
> the one template that honoured it has been removed.

## Secrets per install shape

What a fresh install of each documented values example ends up with, using the
chart's defaults: the Secrets Helm renders, plus the ones the in-cluster secrets
generator creates on external and saas installs (`platform-secrets` and the TLS
keypairs). Operator-created Secrets (pull secret, enrolment and config-sync
tokens, your own datastore Secrets) are not in this list. The render suite pins
it (`scripts/helm-render-tests/44-fresh-install-secret-list.sh`), so a change
here is deliberate.

| Shape (values files) | Secrets |
|---|---|
| Hybrid (`values-required.yaml`) | `agentgateway-secrets`, `neuraltrust-ingress-tls`, `platform-secrets`, `postgresql-secrets`, `redis-secrets`, `trustguard-client-credentials`, `trustguard-secrets` |
| Hybrid, managed datastores (`values-hybrid.yaml.example`) | as Hybrid, without `redis-secrets` |
| Hybrid, TrustGate only (`values-trustgate.yaml.example`) | `agentgateway-secrets`, `neuraltrust-ingress-tls`, `platform-secrets`, `postgresql-secrets`, `redis-secrets` |
| Hybrid, TrustGuard only (`values-trustguard.yaml.example`) | `neuraltrust-ingress-tls`, `platform-secrets`, `postgresql-secrets`, `redis-secrets`, `trustguard-secrets` |
| Hybrid, red teaming only (`values-red-teaming.yaml.example`; adds `data-plane-jwt-secret` to any hybrid shape) | `data-plane-jwt-secret`, `neuraltrust-ingress-tls`, `platform-secrets`, `postgresql-secrets`, `redis-secrets` |
| Hybrid with in-cluster GPU firewall (`values-required.yaml` + `values-dataplane-gpu.yaml.example`) | as Hybrid, plus `firewall-secrets` |
| External (`values-external.yaml.example`) | `agentgateway-configsync-tls`, `neuraltrust-ingress-tls`, `platform-secrets`, `postgresql-secrets`, `trustguard-configsync-tls` |
| External, TrustGuard only (+ `values-external-trustguard-only.yaml.example`) | `neuraltrust-ingress-tls`, `platform-secrets`, `postgresql-secrets`, `trustguard-configsync-tls` |
| External, self-hosted observability (+ `values-observability-self-hosted.yaml.example`) | as External |
| External, managed datastores (`values-managed-datastores.yaml.example`) | none: that example sets `autoGenerateSecrets: false`, so you create them |
| Central control plane (`deploymentMode: saas`) | `agentgateway-configsync-tls`, `databridge-southbound-tls`, `neuraltrust-ingress-tls`, `platform-secrets`, `postgresql-secrets`, `trustguard-configsync-tls` |
| Dedicated TrustGate (`values-dedicated.yaml.example`) | `platform-secrets`, `redis-secrets` |

## Full secret catalog

Every Secret and key the chart knows about, in one table. All of them follow the
auto-generate + `lookup`-preserve model unless the Notes column says otherwise:
under `global.autoGenerateSecrets: true` they are created on first install and
reused on upgrade.

Two columns that are easy to confuse: **Key** is the key name stored inside the
Kubernetes Secret. That is not always the environment variable the container
sees — where a Deployment maps a key to a differently-named variable, the Notes
column says so.

On names: **TrustGate** is the product; **AgentGateway** is its chart and
Kubernetes identity, so its resources are `agentgateway-*`. TrustGuard uses the
same name in both places.

**What a Secret holds.** Only credentials. Connection settings — ClickHouse host,
ports, user and database, a Redis URL without a password, the collector endpoint,
the TrustGuard client id under the in-cluster generator — are configuration, set
as plain values on each workload from `global.*` and the service's values. The one
exception is `postgresql-secrets`, which keeps its connection keys because
operators and DataAgent read it as a contract.

A Secret the chart owns is rendered only when it has something to hold. Under the
in-cluster generator, `alertengine-secrets`, `trustguard-secrets`,
`agentgateway-secrets`, `datacore-secrets`, `clickstack-collector-secrets`,
`data-plane-jwt-secret`, `control-plane-secrets`, `firewall-secrets`,
`trustguard-client-credentials` and the DataAgent Secrets often have nothing left,
so they are not rendered, and workloads load them with an optional `envFrom` while
the chart owns them (it stays required under `preserveExistingSecrets` or
`autoGenerateSecrets: false`, where you supply them). An upgraded install keeps the
copies an earlier chart wrote, because they carry `helm.sh/resource-policy: keep`;
nothing reads them any more, and explicit `env` entries outrank whatever an old
`envFrom` copy still holds. You may delete them.

| Secret | Kubernetes Secret | Key | Notes |
|---|---|---|---|
| AgentGateway server key | `agentgateway-secrets` | `SERVER_SECRET_KEY` | auto-generated |
| AgentGateway MCP STS signing | `agentgateway-secrets` | `STS_SIGNING_KEY` | auto-generated RSA PKCS#1 private key (RS256), lookup-preserved so MCP tokens survive upgrades; pre-provisioned installs get one generated by `create-secrets.sh`, or pass your own PEM with `--secret agentgateway-secrets/STS_SIGNING_KEY=@key.pem` |
| AgentGateway DB password | `agentgateway-secrets` | `DB_PASSWORD` | **External only** — auto-generated (app reads `DB_PASSWORD`, not `DATABASE_PASSWORD`); **omitted when `agentgateway.database.iamAuth=true`**. In **hybrid** the password comes from the shared `postgresql-secrets` (see below). |
| AgentGateway raw-telemetry Postgres | `postgresql-secrets` → `DB_*` env | (discrete parts) | **Hybrid only** — the telemetry exporter falls back to the service `DatabaseConfig` (`DB_HOST` / `DB_PASSWORD` / …) when no `dsn_env` is set (RUN-1086). `SENSIBLE_PG_DSN` is no longer written or injected. |
| TrustGuard admin JWT | `trustguard-secrets` | `ADMIN_JWT_SECRET` | auto-generated |
| TrustGuard token signing | `trustguard-secrets` | `TRUSTGUARD_TOKEN_SIGNING_SECRET` | auto-generated |
| Support telemetry enrolment token | operator Secret named in `global.observability.supportTelemetry.enrolment.existingSecret` (e.g. `neuraltrust-support-telemetry`), or `neuraltrust-watchdog-support-telemetry` when supplied inline as `enrolment.token` | `ENROLMENT_TOKEN` (`enrolment.secretKey`) | **External and saas, only with support telemetry on.** **Never** auto-generated: NeuralTrust issues it for your organization and region. Read by the watchdog, which exchanges it for a short-lived token to send the allowlisted health metrics. |
| TrustGuard Redis events | `trustguard-secrets` | `REDIS_EVENTS_SECRET` | auto-generated; authenticates cache pub/sub events |
| TrustGuard Firewall client | `firewall-secrets` (mounted as env) | `JWT_SECRET` → `NEURAL_TRUST_FIREWALL_SECRET_KEY` | With the in-cluster firewall. Base URL is ConfigMap `NEURAL_TRUST_FIREWALL_BASE_URL` → in-cluster `http://firewall.<ns>.svc.cluster.local`. With the hosted firewall, `FIREWALL_JWT` from `trustguard.firewall.jwtExistingSecret` (or `trustguard-secrets`) instead, and no base URL. |
| TrustGuard DB password | `trustguard-secrets` | `DB_PASSWORD` | **External only** — auto-generated; **omitted when `trustguard.database.iamAuth=true`**. In **hybrid** the password comes from the shared `postgresql-secrets`. |
| TrustGuard raw-telemetry Postgres | `postgresql-secrets` → `DB_*` env | (discrete parts) | Hybrid only, same as AgentGateway (RUN-1086). |
| Shared hybrid Postgres credential | `postgresql-secrets` | `POSTGRES_*` — see [One canonical name per fact](#one-canonical-name-per-fact) | **Hybrid only** — the umbrella renders one shared Secret from `global.postgresql.*` (default `user`/`database` = `neuraltrust`), and every hybrid workload connects as that one role. Containers receive `DB_*` / `POSTGRES_*` names through explicit `env` mappings; those are **not** keys in the Secret. Set `global.postgresql.existingSecret.name` to supply your own instead — but then the chart injects it with `envFrom` and cannot rename anything, so **your keys must be `DB_HOST` / `DB_PORT` / `DB_USER` / `DB_PASSWORD` / `DB_NAME` / `DB_SSL_MODE`** (gateways) and the canonical `POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` / `POSTGRES_PASSWORD` / `POSTGRES_DB` family (DataAgent, and data-plane-api, which reads them by reference and takes `POSTGRES_DB` as `POSTGRES_DATABASE`). Under a token login data-plane-api reads no `POSTGRES_PASSWORD`. |
| Shared hybrid Redis credential | `redis-secrets` | `REDIS_HOST` / `REDIS_PORT` / `REDIS_PASSWORD` / `REDIS_USERNAME` / `REDIS_TLS` | **Hybrid only** — taken wholesale with `envFrom`, and rendered from `global.redis.*`. Empty `REDIS_PASSWORD` for the passwordless in-cluster default. Set `global.redis.existingSecret.name` to reuse a pre-created Secret. Without the secrets generator, `helm upgrade` keeps a password only the live Secret holds (`lookup`); with it, the password comes from values or that Secret only (see "Hybrid installs" above). TLS is stored once as `REDIS_TLS`, which is the name TrustGuard reads; AgentGateway reads `REDIS_TLS_ENABLED` and is given that name through an explicit `env` mapping, so a supplied Secret only needs `REDIS_TLS`. |
| Shared TrustGuard client creds | `trustguard-client-credentials` | `CLIENT_ID` / `CLIENT_SECRET` | Only when TrustGate and TrustGuard are both enabled: TrustGate is the only client. Under the in-cluster generator the secret comes from `platform-secrets/TRUSTGUARD_CLIENT_SECRET`, the id is a plain value on both Deployments, and this Secret is not rendered. id defaults to `agentgateway-platform`; secret auto-generated (or `global.v2.trustguardClientSecret`). Injected into both AgentGateway (`TRUSTGUARD_CLIENT_ID`/`_SECRET`) and TrustGuard (`TRUSTGUARD_PLATFORM_CLIENT_ID`/`_SECRET`) so the pair matches. Setting `global.v2.trustguardClientSecret` or `trustguardClientSecretName` keeps the pair with either product alone, for a client or server outside this release. The prerelease `v2-trustguard-client-secret` values are copied during upgrade. |
| DataAgent Postgres | `postgresql-secrets` (shared) | `POSTGRES_HOST` / `PORT` / `USER` / `PASSWORD` / `DB` / `SSLMODE` | **Hybrid** — DataAgent builds a libpq keyword connection string from these parts when `DATABASE_URL` is unset (RUN-1093). It connects as `global.postgresql.user` (default `neuraltrust`). |
| DataAgent enrolment token | operator Secret (e.g. `dataagent-enrolment-trustgate`), or `dataagent-secrets` / `dataagent-trustguard-secrets` when supplied inline | `ENROLMENT_TOKEN` (configurable key) | **Never** auto-generated — from `agentgateway.dataagent.enrolment` / `trustguard.dataagent.enrolment`. With the preferred `existingSecret.name` path the chart-managed `dataagent-*-secrets` render empty and the token is read straight from your Secret. **Scoped to the control plane you dial:** NeuralTrust hosted → issue in the same `global.saasRegion`; customer `saas` → issue from *that* console (`global.controlPlane.domain`). |
| AlertEngine DB password | `alertengine-secrets` | `DB_PASSWORD` | auto-generated (own `alertengine` DB; external only); **omitted when `alertengine.database.iamAuth=true`** |
| AlertEngine auth JWT | `alertengine-secrets` | `AUTH_JWT_SECRET` | auto-generated — must match the app BFF token signer for UI auth |
| AlertEngine encryption key | `alertengine-secrets` | `APP_ENCRYPTION_KEY` | auto-generated (AES-256-GCM for integration secrets) |
| DataCore JWT | `datacore-secrets` | `AUTH_JWT_HS256_SECRET` | auto-generated |
| DataCore DB password | `datacore-secrets` | `POSTGRES_PASSWORD` | auto-generated (own `datacore` DB; external only); **omitted when `datacore.database.iamAuth=true`** (`POSTGRES_LOGIN=aws`) |
| DataCore / AlertEngine / clickstack / data-plane-api ClickHouse password | `clickhouse` | `admin-password` | **shared** — all read `CLICKHOUSE_PASSWORD` from the in-cluster `clickhouse` secret via `clickhouse.existingSecret` (`dataPlane.components.clickhouse.existingSecret` for data-plane-api; no per-service key). External ClickHouse: point `existingSecret.name`/`key` at your secret. |
| Hybrid ClickStack OTLP | primary DataAgent enrolment Secret + in-memory access JWT | `ENROLMENT_TOKEN` (egress exchanges at DataCore) | **Hybrid — mandatory when TrustGate and/or TrustGuard enabled.** No direct bearer on apps (or watchdog). Local `clickstack-egress-collector` on the primary DataAgent exchanges enrolment for a short-lived OTLP JWT. Requires per-product `*.dataagent.enrolment`. data-plane-only hybrid skips this (watchdog then has no default OTLP endpoint). Air-gapped / local-only product telemetry → `global.deploymentMode: external`. |
| Hybrid config-sync token (TrustGate / TrustGuard) | operator Secrets (e.g. `agentgateway-config-sync`, `trustguard-config-sync`) | `CONFIG_SYNC_TOKEN` | **On by default in hybrid** (mode-derived) for each enabled product. Never auto-generated — the console issues it and the control plane verifies it. Prefer `agentgateway.configSync.existingSecret` / `trustguard.configSync.existingSecret`; do not restate `enabled: true`. Set `configSync.enabled: false` only for Postgres-managed configuration. **Scoped to the control plane you dial:** NeuralTrust hosted → same `global.saasRegion` (EU token ≠ US); customer `saas` → that console. |
| Config-sync LKG cache key (TrustGate / TrustGuard) | `agentgateway-secrets`, `trustguard-secrets` | `CONFIG_SYNC_LKG_KEY` | **Auto-generated** (32 random bytes) **while the chart owns the service Secret** — that is, `global.autoGenerateSecrets: true` and `global.preserveExistingSecrets: false`, the default. Reused across upgrades via `lookup`, delivered through `envFrom`. It encrypts only the local last-known-good snapshot file, which lives on an `emptyDir` and is discarded on restart anyway; the runtimes use it purely as the AES-256-GCM key for that file. Override with `configSync.lkgKey`. Putting the key in your `configSync.existingSecret` has no effect on this path: the chart deliberately does not consult the cluster to discover it, because a `lookup`-dependent reference renders differently under `helm upgrade` than under `helm template` or ArgoCD.<br><br>**Under `autoGenerateSecrets: false` or `preserveExistingSecrets: true` the chart owns no Secret to generate it into, so you must add `CONFIG_SYNC_LKG_KEY` (base64, decoding to exactly 32 bytes) to your `configSync.existingSecret` yourself.** The data planes refuse to start without it. `create-secrets.sh` writes it for you into whichever Secret `configSync.existingSecret.name` names, and lists the console-issued `CONFIG_SYNC_TOKEN` that goes next to it as a value only you can supply. |
| External config-sync gRPC TLS (TrustGate / TrustGuard) | `agentgateway-configsync-tls`, `trustguard-configsync-tls` | `tls.crt`, `tls.key`, `ca.crt` | **Chart-generated infrastructure — nothing for you to create, and their presence does not mean config-sync is enabled.** The control plane always starts the config-sync gRPC *server*; whether data planes *dial* it is a separate switch that external leaves off (configuration comes from PostgreSQL). See [README-EXTERNAL.md](./README-EXTERNAL.md) for the two-halves explanation. **External only, and only under a deployed `config.appEnv`** (`prod`/`production`/`staging`/`stage`). Auto-generated self-signed CA + server certificate; the control plane serves it, the data planes verify against the CA. Never rotated (`lookup` + `resource-policy: keep`). Bring your own with `configSync.grpcTls.existingSecret` (`kubernetes.io/tls`, must include `ca.crt`); setting `autoGenerate: false` without one is rejected at render, because the control plane cannot start without a keypair. |
| External ClickStack OTLP token | `clickstack-collector-secrets` | `OTLP_AUTH_TOKEN`, `OTEL_EXPORTER_OTLP_HEADERS` | **External only** — auto-generated (or `clickstack-otel-collector.otlpAuthToken`). `OTLP_AUTH_TOKEN` is what the collector enforces; `OTEL_EXPORTER_OTLP_HEADERS` is `authorization=<same token>` and is mounted on TrustGuard / AgentGateway / watchdog via `secretKeyRef`. |
| Control-plane app auth | `control-plane-secrets` | `AUTH_SECRET` | generated or reused session-signing key. The app reads `AUTH_SECRET` first and falls back to `NEXTAUTH_SECRET` only when it is empty, so the chart no longer stores or injects `NEXTAUTH_SECRET`; a value left in an existing Secret is unread |

AlertEngine URLs are non-secret values wired directly into the control-plane app
Deployment, alongside the other backend service URLs. On first
install, missing Secrets/keys are created; later upgrades reuse them with `lookup`.

- **Postgres (hybrid)**: no chart-managed schema migration. Application migrations
  own their tables in the shared `neuraltrust` database
  (`trustgate_migration_versions` / `trustguard_migration_versions` are already
  namespaced). For **in-cluster PostgreSQL** the umbrella renders
  `control-plane-postgresql` with `POSTGRES_USER=neuraltrust` /
  `POSTGRES_DB=neuraltrust`, the pair every hybrid workload shares. For an
  **external / managed** PostgreSQL the DBA (or Terraform) pre-creates the database
  and login role; point the chart at it via `global.postgresql.deploy: false` +
  host/user/password (or `global.postgresql.existingSecret.name`).
- **Roles and databases on the chart's own PostgreSQL (chart 2.7.0+)**: external
  mode gives each service its own database, and the PostgreSQL image creates only
  the pair above, so a `control-plane-postgresql-bootstrap` Job creates the rest.
  Per deployed service it creates the role with the password already in that
  service's Secret — `agentgateway-secrets` / `trustguard-secrets` /
  `alertengine-secrets` (`DB_PASSWORD`), `datacore-secrets`
  (`POSTGRES_PASSWORD`), or the Secret
  named under `<service>.database.existingSecret` — then creates the database owned
  by it. So generated passwords never need transcribing, and rotating one is
  applied to the role on the next upgrade. Skipped per service when it is not
  deployed, uses `iamAuth`, or shares the bootstrap role, which is every hybrid
  service. It runs only when the chart owns the instance: naming another host,
  `deploy: false`, IAM auth, or
  `global.postgresql.bootstrapJob.enabled: false` all stop it rendering, and its
  target is templated rather than read from `postgresql-secrets`. Managed instances
  stay the DBA's to provision, unless you opt in below.
- **Roles and databases on your own PostgreSQL (opt-in)**: with
  `global.postgresql.deploy: false` and `host` set, `global.postgresql.managedBootstrap.enabled: true`
  renders a `postgresql-managed-bootstrap` Job (post-install and post-upgrade)
  that does the same against your instance, plus the control-plane role and
  database, which no image created there. It logs in with the admin login in the
  Secret named by `managedBootstrap.adminSecret.name` (keys `username` and
  `password`, renamable), which needs `CREATEROLE` and `CREATEDB`, not superuser.
  A role that already exists keeps everything but its password, which the Job
  sets to the one in its service's Secret on every run.
  The control-plane password comes from `global.postgresql.passwordSecret` or
  `postgresql-secrets`. It also creates `managedBootstrap.extensions`
  (default `pgcrypto`, which TrustGuard's migrations need) in every database, as
  each database's owner. On Azure Flexible Server, allow-list them first in the
  `azure.extensions` server parameter; a failure is logged, not fatal. Password
  auth only: with `authMode: iam` the roles are IAM or Entra principals your
  cloud tooling creates, and the render fails if you enable it.
- **Privileges on a database you provision**: two services create a schema
  when they migrate, so their roles need `CREATE` on their database. Owning the
  database gives it; otherwise run `GRANT CREATE ON DATABASE <db> TO <role>;`
  for each:
  - the console's role (`POSTGRES_USER` on `POSTGRES_DB`): its `init-db`
    migrations create the `inventory` schema.
  - TrustGuard's role (`trustguard.database.user` on `trustguard.database.name`,
    both default `trustguard`): its control plane creates the `v2` schema at
    startup.

  Check as each role with
  `SELECT has_database_privilege(current_user, current_database(), 'CREATE');`.
  This applies where the console and the TrustGuard control plane run (external
  and saas); a hybrid install runs neither and needs no such grant.

  In external mode, a `postgresql-schema-preflight` hook runs that query as
  each role on a first install and fails it when the answer is `false`
  (`global.postgresql.schemaPreflight.enabled`: `auto` by default, `true` to
  check every upgrade too, `false` to turn it off). Host, role and database
  come from values; passwords are optional references to the Secrets the
  services read. A password not readable yet (the chart's own Secret, on a
  first install) or a login that fails is logged and skipped, not fatal.
- **In-cluster Redis** (`redis`) is passwordless by default. Set
  `global.redis.password` / `global.redis.existingSecret.name` for a hosted /
  authenticated Redis; the chart stores it in the shared `redis-secrets` Secret
  every hybrid workload envFrom's.
- **Endpoints are declared once (chart 2.6.0+).** `host`, `port` and `sslMode`
  under any `<service>.database`, and `host`, `port`, `username` and `tls` under
  any `<service>.redis`, fall back to `global.postgresql` / `global.redis` before
  falling back to the in-cluster Service names. A managed Aurora/ElastiCache is
  therefore named once on the global blocks rather than repeated per service, in
  external mode as well as hybrid. A per-service value still wins, so an overlay
  can send one service elsewhere. What stays per-service is identity, not
  endpoint: in external mode each service keeps its own role and database via
  `database.name` / `database.user`.

  Exactly these keys inherit: `host`, `port` and `sslMode` under
  `<service>.database`, and `host`, `port`, `username`, `tls` and `password` under
  `<service>.redis`. Their neighbours — `tlsInsecureVerify`, `db`, `iamAuth`,
  `awsRegion`, `cacheName`, `awsServerless` — have no `global.*` counterpart, so
  setting them on a global block does nothing.

  Because an empty value inherits, switching an inherited flag back off for one
  service needs a **quoted** string: `tls: "false"` in a values file, or
  `--set-string <service>.redis.tls=false`. A bare `--set …redis.tls=false`
  renders as an empty string and therefore inherits the global `true` instead.
  The same applies to `username`, where `""` cannot mean "AUTH as the default
  user" while a global ACL username is set.

  One credential deserves care: `global.redis.password` reaches all three cache
  consumers, but the Redis this chart deploys runs without `--requirepass`. A
  password set while `global.redis.deploy: true` and `global.redis.host` is empty
  is therefore rejected at render, because every consumer would fail to
  authenticate against the chart's own Redis.
- **Shared ClickHouse credential**: DataCore, AlertEngine, `clickstack-otel-collector`
  and `data-plane-api` read the ClickHouse password from the single
  `clickhouse` secret (key `admin-password`) — none store their own
  `CLICKHOUSE_PASSWORD`. Override per service with
  `datacore.clickhouse.existingSecret` / `alertengine.clickhouse.existingSecret` /
  `clickstack-otel-collector.clickhouse.existingSecret` /
  `data-plane-api.dataPlane.components.clickhouse.existingSecret`. For
  external ClickHouse (`infrastructure.clickhouse.deploy=false`), point these at the
  secret matching `infrastructure.clickhouse.external.secretName`/`secretKey`, and set
  the ClickHouse host to your endpoint (a dotted/FQDN host is used verbatim; a bare
  name expands to `<name>.<namespace>.svc.cluster.local`).
- **`data-plane-api` PostgreSQL backend (hybrid default)**: in hybrid the API
  reads its evaluation store from PostgreSQL (`SQL_DATABASE=postgres`), so it needs
  no ClickHouse. It resolves its five `POSTGRES_*` connection vars from the
  umbrella-managed `postgresql-secrets` (keys `POSTGRES_HOST`/`POSTGRES_PORT`/
  `POSTGRES_USER`/`POSTGRES_PASSWORD`/`POSTGRES_DB`) by default — the password is
  ALWAYS a `secretKeyRef` (never inlined). For an EXTERNAL PostgreSQL, set the
  non-secret scalars under
  `data-plane-api.dataPlane.components.api.database.postgresql.{host,port,user,database}`
  (they override the matching Secret key) and/or point `…database.postgresql.existingSecret.name`
  (with an optional `keys` map) at a pre-created Secret holding the password. A
  `postgres-migrations` initContainer runs the API image with the API's own
  environment and applies the idempotent tables and indexes, so it needs no
  credential of its own — under Entra ID it uses the same token path as the API.
  The schema defaults to `public`; set `…database.postgresql.schema` to use a
  custom pre-created schema. The configured role needs `USAGE` and `CREATE` on
  that schema. data-plane-api itself does not need database-level `CREATE`;
  where the console also runs and both use the default `postgresql-secrets`
  role, the console's grant applies to that role (see above).
  The ClickHouse credential below applies only when the API is on ClickHouse
  (external mode, or hybrid pinned to an external ClickHouse).
- **Optional IAM DB/Redis auth (AWS)**: the Go services accept
  `database.iamAuth` / `redis.iamAuth`. When `database.iamAuth` is **unset**, it
  inherits `global.postgresql.authMode=iam` (AUT-392) so an umbrella IAM setting
  cannot silently fall back to password auth on TrustGate / TrustGuard /
  DataCore / AlertEngine. An explicit per-service `true`/`false` still wins.
  When on they emit `POSTGRES_LOGIN=aws` (Postgres) or
  `REDIS_LOGIN=aws`/`REDIS_CACHE_NAME`/`REDIS_IAM_AUTH` (Redis) and ship no
  static password. AgentGateway and TrustGuard mint RDS **and** ElastiCache
  SigV4 tokens at connect time (require IRSA + `redis.{username,tls,cacheName}`;
  set `redis.awsServerless=true` for ElastiCache Serverless). `data-plane-api`
  Redis IAM uses `api.redis.iamAuth` (`REDIS_AUTH_MODE=aws_iam`). AlertEngine
  (v0.4.0+) mints RDS IAM tokens via `database.iamAuth` / inherited global auth
  mode (`DB_AUTH_MODE=iam`) and requires `database.awsRegion` → `AWS_REGION`.
  RDS IAM is also live for the Python control-plane
  (`controlPlane.components.postgresql.authMode: iam`).
  Every IAM service needs a region: IRSA supplies a role and a token file but no
  region, and the SigV4 signer fails without one. Set it once as
  `global.postgresql.awsRegion` — AgentGateway and TrustGuard fall back to it,
  and `<chart>.database.awsRegion` overrides per chart.
  Use `values-managed-datastores.yaml.example` as the tracked starting point.
- **Optional IAM DB auth (GCP)**: Cloud SQL and AlloyDB IAM database auth, in
  every deployment mode. Set `global.postgresql.authMode: iam` and
  `global.gcpIdentity.method: workload-identity`. Every PostgreSQL client then
  gets `POSTGRES_LOGIN=gcp` and mints a token from Application Default
  Credentials (GKE Workload Identity) for every new connection, instead of
  using a static password. The clients are TrustGate, TrustGuard, DataAgent,
  DataCore, AlertEngine, data-plane-api, and the control-plane API
  and app. One token serves Cloud SQL and AlloyDB alike.
  - **Users.** Each database user is a Google service account's email without
    `.gserviceaccount.com` (`trustguard-db@my-project.iam`): the control plane's
    is `global.postgresql.user` (also every hybrid client's), the others
    `<service>.database.user`. The full email is refused at render.
  - **Identities.** Map each Google service account to its Kubernetes
    ServiceAccount with `<service>.serviceAccount.annotations`
    (`iam.gke.io/gcp-service-account`), and
    `control-plane-api.controlPlane.serviceAccount.annotations` for the shared
    `control-plane` one, or annotate them all with one account through
    `global.gcpIdentity.serviceAccount` + `applyGlobally: true`.
  - **TLS.** `global.postgresql.sslMode` must be `require`, `verify-ca` or
    `verify-full`.
  - **Instance setup, once per service account.** Enable the
    `alloydb.iam_authentication` (AlloyDB) or `cloudsql.iam_authentication`
    (Cloud SQL) flag. Create the user with
    `gcloud alloydb users create <user> --type=IAM_BASED` or
    `gcloud sql users create <user> --type=cloud_iam_service_account`. Grant
    `roles/alloydb.databaseUser` + `roles/serviceusage.serviceUsageConsumer`
    (AlloyDB) or `roles/cloudsql.instanceUser` + `roles/cloudsql.client` (Cloud
    SQL), and `roles/iam.workloadIdentityUser` for
    `<project>.svc.id.goog[<namespace>/<serviceaccount>]`. Then, as an admin,
    create each database owned by its user:
    `CREATE DATABASE trustguard; ALTER DATABASE trustguard OWNER TO "trustguard-db@my-project.iam";`,
    and in the TrustGuard database `CREATE EXTENSION IF NOT EXISTS pgcrypto;`.
    The bootstrap Jobs never run under IAM auth.
- **Optional Redis IAM auth and Redis Cluster (GCP)**: for Memorystore for Redis
  Cluster (or Valkey) with IAM auth, set on `global.redis`:
  - `deploy: false`, `host` = the discovery endpoint and `tls: "true"`;
  - `authMode: iam` with `global.gcpIdentity` set. TrustGate, TrustGuard and
    data-plane-api then get `REDIS_LOGIN=gcp` and send a Google access token as
    the AUTH password; no Redis password is needed;
  - `cluster: true` (`REDIS_CLUSTER=true`) for a cluster client. A Redis Cluster
    has database 0 only, so a non-zero `agentgateway.redis.db`,
    `trustguard.redis.db` or data-plane-api `redis.db` is refused;
  - `caSecret.name` for a Secret holding the server CA bundle (key `ca.pem` by
    default), mounted at `/etc/neuraltrust/redis-ca/ca.pem`
    (`REDIS_TLS_CA_FILE`) and handed to data-plane-api's evaluation Jobs. For
    Memorystore: `gcloud redis clusters get-cluster-certificate-authority
    <cluster>`, every certificate it prints, in one file.

  Each service account needs `roles/redis.dbConnectionUser`. Leave any
  `<service>.redis.existingSecret` password unset: it is not used.
- **Firewall Redis cache**: on by default and recommended; the firewall works
  without it. The chart writes `FIREWALL_CACHE_REDIS`, `REDIS_HOST`,
  `REDIS_PORT`, `REDIS_DB` and, when set, `REDIS_USERNAME` / `REDIS_TLS` from
  `global.redis` into `firewall-config`. The password is read from
  `global.redis.existingSecret` (key `keys.password`, default `REDIS_PASSWORD`)
  when that is set, as every other Redis consumer reads it; an inline
  `global.redis.password` goes in `firewall-secrets` as `REDIS_PASSWORD`. The
  cache is left off when no Redis
  exists (`global.redis.deploy=false` with no host), and against a Redis
  Cluster, which the firewall client does not support. A firewall pod with
  `REDIS_HOST` set exits if it cannot reach Redis at startup. Opt out with
  `firewall.firewall.redis.enabled=false`.

  IAM logins mint a token per connection, so no password is shipped:
  - **GCP Memorystore**: `global.redis.authMode=iam` with `global.gcpIdentity`
    (`REDIS_LOGIN=gcp`), shared with the other Redis clients.
  - **AWS ElastiCache**: `firewall.firewall.redis.login=aws` with `iamUser`
    (the IAM user ID) and `iamCacheName` (the replication group ID); `iamRegion`
    when IRSA does not set `AWS_REGION`. The `firewall` ServiceAccount's role
    (`global.irsa` or `firewall.firewall.serviceAccount.annotations`) needs
    `elasticache:Connect` on the replication group and the user.
  - **Azure Cache for Redis / Azure Managed Redis**:
    `firewall.firewall.redis.login=azure` with `global.azureIdentity`. Workload
    identity gets the pod label and ServiceAccount annotation, managed identity
    and service principal get the `AZURE_*` env. Give the identity a data access
    policy on the cache.
- **Each selected product DataAgent** renders when its nested `dataagent`
  has either `enrolment.token` or (preferred)
  `enrolment.existingSecret.name` (never generated). The JWT
  carries `tenant_id` and `instance_id` — do not set them in Helm values.
  Its `DATABASE_URL` and `DB_PASSWORD` auto-derive from shared hybrid
  `postgresql-secrets`; overlay the product's `dataagent.database.host` +
  `database.password` only to opt out. Prefer
  `agentgateway.dataagent.enrolment.existingSecret` /
  `trustguard.dataagent.enrolment.existingSecret` so tokens never enter Helm
  values or release history. When chart secret generation is disabled, also set
  each product's `dataagent.existingSecret.name` to a Secret containing
  `DATABASE_URL` and `DB_PASSWORD`.

## Shared platform Secret (`platform-secrets`)

Several credentials above are read by more than one service — a signing key on one
side and a validator on the other. Each subchart used to generate its own copy, so
the copies could hold different values and produce silent `401`s.

`platform-secrets` is the single generator for all of them. Consumers reference it
instead of the per-service Secret, and the per-service Secrets in the table above
**keep being written for one release** so a rollback still finds the values.

Upgrades adopt whatever the live per-service Secret holds, so **nothing rotates**.
Resolution order per key: `global.platformSecret.values` → live `platform-secrets`
→ the legacy Secret below → generate (only where the chart owns the value).

| Logical key | Adopted from | Value | Emitted when |
|---|---|---|---|
| `SERVER_SECRET_KEY` | `agentgateway-secrets` / `SERVER_SECRET_KEY` | generated | external, TrustGate |
| `ADMIN_JWT_SECRET` | `trustguard-secrets` / `ADMIN_JWT_SECRET` | generated | external, TrustGuard |
| `TRUSTGUARD_TOKEN_SIGNING_SECRET` | `trustguard-secrets` / `TRUSTGUARD_TOKEN_SIGNING_SECRET` | generated | external, TrustGuard |
| `REDIS_EVENTS_SECRET` | `trustguard-secrets` / `REDIS_EVENTS_SECRET` | generated | external, TrustGuard |
| `JWT_SECRET` | `firewall-secrets` / `JWT_SECRET` | generated | when this release deploys the firewall. An external firewall's key comes from `global.firewall.existingSecret` |
| `DATA_PLANE_JWT_SECRET` | `data-plane-jwt-secret` / `DATA_PLANE_JWT_SECRET` | generated | external, data plane |
| `CONTROL_PLANE_JWT_SECRET` | `control-plane-secrets` / `CONTROL_PLANE_JWT_SECRET` | generated | external |
| `CONTROL_PLANE_TOKEN_SIGNING_KEY` | `control-plane-secrets` / `CONTROL_PLANE_TOKEN_SIGNING_KEY` | generated | external, when [token signing](#control-plane-token-signing) is on |
| `AUTH_SECRET` | `control-plane-secrets` / `AUTH_SECRET` | generated | external |
| `AUTH_JWT_HS256_SECRET` | `datacore-secrets` / `AUTH_JWT_HS256_SECRET` | generated | external |
| `AUTH_JWT_SECRET` | `alertengine-secrets` / `AUTH_JWT_SECRET` | generated | external |
| `APP_ENCRYPTION_KEY` | `alertengine-secrets` / `APP_ENCRYPTION_KEY` | generated | external |
| `AUTH_SECRET_KEY` | `control-plane-secrets` / `AUTH_SECRET_KEY` | generated on install only | external |
| `MCP_OAUTH_CLIENT_SECRET` | `control-plane-secrets` / `MCP_OAUTH_CLIENT_SECRET` | generated | external, when MCP OAuth is on |
| `MCP_OAUTH_SIGNING_KEY` | `control-plane-secrets` / `MCP_OAUTH_SIGNING_KEY` | a key you supply, else generated: by the in-cluster secrets generator into this Secret when it writes it (adopting `mcp-oauth-signing` first), otherwise into its own `mcp-oauth-signing` Secret by a hook Job | external, when a key exists |
| `AGENTGATEWAY_M2M_PRIVATE_KEY` | `control-plane-secrets` / `AGENTGATEWAY_M2M_PRIVATE_KEY` | a key you supply, else generated: by the in-cluster secrets generator into this Secret when it writes it, with its public half `ADMIN_M2M_PUBLIC_KEYS` derived next to it (adopting `agentgateway-m2m-keys` first), otherwise into its own `agentgateway-m2m-keys` Secret by a hook Job | external/saas, when a key pair exists |
| `ENROLMENT_INTROSPECTION_TOKEN` | `datacore-secrets` / `ENROLMENT_INTROSPECTION_TOKEN` | generated | **saas** |
| `DATACORE_SERVICE_TOKEN` | `databridge-secrets` / `DATACORE_SERVICE_TOKEN` | **= `ENROLMENT_INTROSPECTION_TOKEN`** | **saas** |
| `ENROLMENT_SIGNING_SECRET` | `datacore-secrets` / `ENROLMENT_SIGNING_SECRET` | generated | **saas** |
| `CONFIG_SYNC_SIGNING_SECRET` | `datacore-secrets` / `CONFIG_SYNC_SIGNING_SECRET` | generated | **saas** — DataCore mints private-gateway install JWTs with it; AgentGateway/TrustGuard admin verify it as `CONFIG_SYNC_JWT_SECRET` |
| `TELEMETRY_JWT_PRIVATE_KEY_PEM` | `datacore-secrets` / `TELEMETRY_JWT_PRIVATE_KEY_PEM` | RSA PKCS#1 | **saas** |

Without `CONFIG_SYNC_SIGNING_SECRET`, DataCore's `POST /v1/admin/credentials` returns HTTP 501 `"not implemented"` and the console private-gateway wizard fails after creating the gateway row.

**Adopted only** means the chart never invents the value — the key is omitted
until you supply it, because an operator owns it.

**Generated on install only** applies to `AUTH_SECRET_KEY`, which encrypts SSO
client secrets and SMTP credentials at rest. It is a different key from
`AUTH_SECRET`, which signs sessions — one value for both signing and encryption
would be key reuse. The app ships a built-in default, so any install running
without this key has already encrypted rows with that default; handing it a new
key on upgrade would make those rows undecryptable. A fresh install therefore gets
a real key, an upgrade leaves it absent, and you can adopt one deliberately by
pinning `global.platformSecret.values.AUTH_SECRET_KEY` once the existing
ciphertext no longer matters (SSO client secrets and SMTP credentials have to be
re-entered afterwards).

Never `kubectl apply` the output of `helm template` to an existing release. Helm
renders every template as an *install*, so the output carries a freshly generated
`AUTH_SECRET_KEY` (and new values for the other generated keys). Applying it rotates
the at-rest encryption key and makes anything already encrypted unreadable. Use
`helm upgrade`, which resolves these keys from the live Secret. For the same reason
a `helm template`-based diff shows spurious credential changes.

Credentials that only one service reads stay in their own Secret and are **not**
here — third-party API keys (`OPENAI_API_KEY`), the TrustGuard client credential
pair, and every per-service database password. Copying those in would create a
second copy nobody reads, which is the drift this Secret exists to prevent.

**Emitted when** keeps an install down to the credentials its services actually
read, so a hybrid install carries far fewer keys than an external one. A key
already present in a live `platform-secrets` is kept even when this install's
shape does not ask for it, so an upgrade never drops a credential just because a
product was turned off.

That carry-over only covers keys that still have a registry row: the check runs
inside the loop over the registry, so a key whose row is removed is no longer
visited and disappears from the Secret on the next upgrade. Retiring a row is
therefore a deliberate decision to delete the key, not a way to leave it behind.

### Control-plane token signing

`CONTROL_PLANE_TOKEN_SIGNING_KEY` signs the tokens the app and the watchdog's
usage export send to control-plane-api, with `iss`, `aud` and a short `exp`. It
applies to external and saas installs. `global.controlPlaneTokenSigning.enabled`
decides whether the install uses it:

| Value | Result |
|---|---|
| `auto` (default) | On for a new install. A `helm upgrade` leaves the release as it is: on if the live Secret already holds the key, off if it does not. `helm template`, which Argo CD runs, always renders a new install, so there it is on |
| `true` | On, for upgrades too |
| `false` | Off. Every service keeps the older token format, which control-plane-api still accepts |

**Turning it on for an existing install.** Set
`global.controlPlaneTokenSigning.enabled: true` and run `helm upgrade`. The chart
creates the key, and control-plane-api, the app and the watchdog (when usage
export is on) restart with it. While they restart, a control-plane-api pod that
does not have the key yet can refuse a call from an app pod that does, so choose a
quiet moment. Afterwards you can remove the setting: `auto` keeps it on. Under
Argo CD this happens on the first sync with this chart version, unless you set
`false`.

It needs control-plane-api v1.31.10 or later. If you pin an older image, set
`false`. If you create your own Secrets, add the key (32 characters or more,
different from `CONTROL_PLANE_JWT_SECRET`). Without it, every service keeps the
older token format.

### MCP OAuth (`global.mcpOAuth`)

An MCP consumer normally needs an identity provider of its own before it can log
in. TrustGate can instead fall back to a built-in provider, with the
control-plane app acting as the OAuth2 authorization server, so a proof of concept
needs no external IdP.

**External mode only.** A hybrid install deploys no control-plane app — it talks
to the hosted platform — so there is no in-cluster issuer to point TrustGate at
and no client secret the two sides could agree on locally. Enabling it in hybrid
fails at render time instead of wiring a login that cannot complete.

**On by default in external, with nothing to configure.** `enabled` is
three-state, because wanting the feature and having the key it needs are separate
questions:

| `global.mcpOAuth.enabled` | Behaviour |
| --- | --- |
| unset (default) | On in external, always off in hybrid. The chart generates the signing key when nothing else provides one. |
| `true` | Required. The render **fails** when no signing key is available, which needs `generateSigningKey: false` and no key of your own. |
| `false` | Never. With no client id the app answers `503` on its MCP OAuth routes. |

```yaml
global:
  mcpOAuth:
    # enabled: left unset — on in external, and the key is generated for you.
    # Optional; only when the app is not served from app.<global.domain>.
    issuer: "https://app.example.com/api/mcp/oauth"
    allowedRedirectHosts: "https://*.mcp.example.com"
```

The two sides must agree on one client secret, so the chart gives both the same
`MCP_OAUTH_CLIENT_SECRET` from `platform-secrets` — the app reads it under that
name, TrustGate as `MCP_DEFAULT_IDP_CLIENT_SECRET`. Both also derive the issuer
from one helper, because a mismatch stays silent until TrustGate tries to fetch
JWKS from an issuer nobody serves. Only the MCP workload gets this configuration;
admin and proxy do not broker logins.

`allowedRedirectHosts` matters: left empty the app accepts an OAuth callback on
**any** https origin. The chart defaults it to `https://*.mcp.<global.domain>`,
the gateway's own MCP wildcard, and **refuses to enable MCP OAuth** when neither
that nor `global.domain` is set, rather than shipping an open redirect. Widen it
only to origins you control.

Two knobs configure only TrustGate's side of the exchange, so leave them at their
defaults unless you have checked the app agrees. `audience` is what TrustGate
validates the `aud` claim against; the app mints it from a compiled-in constant it
does not read from the environment, so the matching defaults are what make it work
and changing one side makes TrustGate reject every token. `scopes` is required by
TrustGate but never requested by the app.

`enabled` accepts `true`/`false` as booleans or as strings, since a Flux
`HelmRelease` sourcing values from a ConfigMap makes every value a string. Anything
that is neither is rejected rather than guessed at.

MCP OAuth also needs the shared platform Secret to be in play, because both sides
read one client secret from it. With `platformSecret.enabled: false`,
`preserveExistingSecrets`, `autoGenerateSecrets: false`, or an operator-owned
`platformSecret.existingSecret`, the chart cannot deliver that key and leaves the
feature off — an explicit `enabled: true` there fails with the reason.

#### The signing key

The app signs with RS256 and loads the key with `importPKCS8`, so it needs an RSA
key in PKCS#8 form, and it must be the *same* key on every replica — otherwise
each one mints its own ephemeral key and tokens stop validating across replicas
and restarts.

Helm's templating cannot produce that key: `genPrivateKey "rsa"` emits PKCS#1,
`"ecdsa"` emits SEC1, and the one generator that does emit PKCS#8 (`"ed25519"`) is
the wrong algorithm. So the chart generates it with a `pre-install,pre-upgrade`
hook Job instead, which:

- runs the **app image this chart already deploys**, so there is no extra image to
  mirror or take through a vulnerability review — Node generates PKCS#8 natively
  and reaches the API server with its projected service-account token;
- writes to its own `mcp-oauth-signing` Secret, kept separate from
  `platform-secrets` because pre-install hooks run before Helm creates any
  manifest, and pre-creating a chart-owned Secret would collide with Helm's
  ownership metadata on a fresh install;
- **never replaces an existing key.** Every run re-reads the Secret first and
  leaves any key it finds alone, because that key signs access tokens already in
  circulation. It also parses what it stores and logs the algorithm and size, so a
  broken key fails the upgrade instead of surfacing as a failed login;
- is skipped entirely as soon as you supply a key of your own, and can be turned
  off with `global.mcpOAuth.generateSigningKey: false` if you want to own the key —
  MCP OAuth then stays off until you do.

When the in-cluster secrets generator writes `platform-secrets` (external and
saas installs, see group A), it mints this key there instead, as a 2048-bit
PKCS#8 key, and this hook does not render. It adopts the key the hook wrote into
`mcp-oauth-signing` first, so tokens already issued keep verifying; that Secret
is then left in place, unread.

Because the Secret is hook-owned rather than release-owned, `helm uninstall` leaves
it in place and a later reinstall keeps the same key.

To supply your own key instead, generate one base64-encoded so it survives a values
file as a single line (the app accepts raw PEM, `\n`-escaped PEM, or base64):

```bash
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 \
  | openssl base64 -A > mcp-oauth-signing.b64
```

Node works too, if you would rather not depend on the local OpenSSL build:

```bash
node -e "const {generateKeyPairSync}=require('crypto');\
const {privateKey}=generateKeyPairSync('rsa',{modulusLength:2048});\
process.stdout.write(Buffer.from(privateKey.export({type:'pkcs8',format:'pem'})).toString('base64'))" \
  > mcp-oauth-signing.b64
```

Then put it in your values file, which must be kept out of git:

```yaml
global:
  platformSecret:
    values:
      MCP_OAUTH_SIGNING_KEY: "<the single line from mcp-oauth-signing.b64>"
```

You only need to supply it once. The chart writes it into `platform-secrets`, which
carries `helm.sh/resource-policy: keep`, and later upgrades adopt it from there.

Prefer keeping it out of your values file altogether? Put it straight into the
Secret and leave every file clean — nothing then appears in `helm get values` or in
stored release revisions:

```bash
kubectl -n <namespace> patch secret platform-secrets --type merge \
  -p "{\"stringData\":{\"MCP_OAUTH_SIGNING_KEY\":\"$(cat mcp-oauth-signing.b64)\"}}"
```

Your key always wins over a generated one. Swapping one in later is a key rotation:
it invalidates tokens signed by the previous key, so nothing does it implicitly.

### AgentGateway Admin API machine credentials (`global.agentgatewayM2m`)

Automation (CI, Agent Factory, provisioning scripts) calls the TrustGate Admin
API with a long-lived `client_id` / `client_secret` pair created in the console
under **Settings → Agent Gateway → Credentials**, and exchanges it for a
5-minute access token at `POST /api/gateway/oauth/token` on the app (ENG-1212).

The app signs those tokens with an RSA private key; TrustGate verifies them with
the matching public key. Only the public half ever reaches TrustGate, so a
compromised data plane cannot mint admin credentials for itself.

**External and saas only.** Hybrid deploys no Admin API (proxy + MCP only) and no
control-plane app, so there is nothing in-cluster to sign or verify. Enabling it
in hybrid fails at render time.

**On by default in external/saas, with nothing to configure.** `enabled` is
three-state, same as MCP OAuth:

| `global.agentgatewayM2m.enabled` | Behaviour |
| --- | --- |
| unset (default) | On in external/saas, always off in hybrid. The chart generates the key pair when nothing else provides one. |
| `true` | Required. The render **fails** when no key pair is available, which needs `generateKeys: false` and no keys of your own. |
| `false` | Never. The Credentials tab stays disabled; console JWTs keep working. |

```yaml
global:
  agentgatewayM2m:
    # enabled: left unset — on in external/saas, and the pair is generated for you.
    # Optional; only when the app is not served from app.<global.domain>.
    issuer: "https://app.example.com"
```

The two sides must agree on `iss` character for character — a trailing slash on
one side 401s every service token. Both derive it from one helper
(`https://app.<global.domain>` unless you set `issuer`). Audiences default to
`trustgate-admin` on both sides; leave them unless you change TrustGate too.

`ADMIN_PLATFORM_CLAIM_REQUIRED` is deliberately not set. Turning it on before
every issuer stamps `platform_admin` locks out platform-admin operations.

Only the Admin workload gets the verifying keys; proxy and MCP do not serve that
API.

#### The key pair

Helm cannot produce PKCS#8 RSA, and the public half has to match the private
half, so the chart generates both with a `pre-install,pre-upgrade` hook Job that:

- reuses the **app image**, through the same shared hook template as the MCP
  OAuth signing key (`templates/_keygen.tpl`);
- writes `AGENTGATEWAY_M2M_PRIVATE_KEY` (raw PKCS#8 PEM) and
  `ADMIN_M2M_PUBLIC_KEYS` (single-line base64-encoded public PEM) into
  `agentgateway-m2m-keys`;
- **never replaces an existing private key**, and backfills the public half from
  it if an interrupted run left only one side;
- is skipped as soon as you supply a pair of your own, and can be turned off
  with `global.agentgatewayM2m.generateKeys: false`.

When the in-cluster secrets generator writes `platform-secrets`, it mints the
pair there instead and this hook does not render: the private key, adopted from
`agentgateway-m2m-keys` when the hook made one, and `ADMIN_M2M_PUBLIC_KEYS`,
always derived from it in the same single-line base64 form, so the two halves
cannot drift apart.

Because the Secret is hook-owned, `helm uninstall` leaves it in place.

To supply your own pair instead — one RSA-2048 pair per environment, never reuse
dev in production:

```bash
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out m2m.key
openssl rsa -in m2m.key -pubout -out m2m.pub
base64 -i m2m.key | tr -d '\n'   # app secret
base64 -i m2m.pub | tr -d '\n'   # TrustGate config
```

```yaml
global:
  platformSecret:
    values:
      AGENTGATEWAY_M2M_PRIVATE_KEY: "<base64 of m2m.key>"
  agentgatewayM2m:
    publicKeys: "<base64 of m2m.pub>"
    # keyId: "2027-02"   # only while two keys are live during rotation
```

The private key goes **only** to the app, the public key **only** to TrustGate.
If the same value appears on both sides, something is wrong. Pinning one half
without the other fails the render rather than shipping a signer TrustGate
cannot verify.

To pin a pair of your own, derive the public half from the private key with
`openssl rsa -in m2m.key -pubout`. `create-secrets.sh` leaves the pair to the hook
Job.

Rotation is the only case that needs a `kid`: set TrustGate `publicKeys` to a
JSON array of `{kid,pem}` holding both keys, switch the app to the new private
key and `keyId`, then drop the old entry once no token signed by it can still
be alive (5 minutes, bounded by `maxTokenTtl`).

### Managing it yourself

```yaml
global:
  platformSecret:
    # Point consumers at your own Secret. It must use the LOGICAL key names
    # from the table above, not the legacy per-service key names.
    existingSecret:
      name: my-platform-secrets
```

Pin individual credentials without owning the whole Secret:

```yaml
global:
  platformSecret:
    values:
      CONTROL_PLANE_JWT_SECRET: "<value>"
```

To stay entirely on the legacy per-service Secrets, set
`global.platformSecret.enabled: false`. `global.preserveExistingSecrets: true`
implies it, since there the operator already owns every per-service Secret.

## Using external secret management

Example with External Secrets Operator:

```yaml
apiVersion: external-secrets.io/v1beta1
kind: ExternalSecret
metadata:
  name: data-plane-jwt-secret
  namespace: neuraltrust
spec:
  secretStoreRef:
    name: vault-backend
    kind: SecretStore
  target:
    name: data-plane-jwt-secret
  data:
    - secretKey: DATA_PLANE_JWT_SECRET
      remoteRef:
        key: neuraltrust/data-plane/jwt-secret
```

### Secret references in TrustGate

That example manages the platform's own Secrets. To keep TrustGate's
credentials (LLM keys, MCP tokens) in your own store, use
`agentgateway.secretStores`: the gateway reads them at request time from
HashiCorp Vault, AWS Secrets Manager, GCP Secret Manager, Azure Key Vault,
CyberArk Conjur, mounted files or env vars. Store access uses the pod's identity
or a Kubernetes Secret you name; values never carry a credential. See
[VALUES_SCENARIOS.md](VALUES_SCENARIOS.md#scenario-trustgate-secret-stores).

## Comparison: auto-generated vs pre-generated

| Feature | Auto-generated | Pre-generated |
|---|---|---|
| Setup effort | None — just deploy | Must create all secrets first |
| Secret creation | Helm creates automatically | User/CI creates before deploy |
| Upgrade behavior | Existing values preserved via `lookup` | Helm never touches secrets |
| Best for | Dev, staging, quick starts | Production with Vault/compliance |

## Security best practices

1. **Use auto-generated secrets for simplicity** — the default is the safest starting point
2. **Use external secret management for production** — Vault, Sealed Secrets, or External Secrets Operator
3. **Never commit secrets to git** — don't store real values in values files that are version-controlled
4. **Rotate secrets regularly** — especially JWT secrets
5. **Restrict access with RBAC** — limit who can read Kubernetes secrets

## Troubleshooting

### Recovering an install whose credentials rotated

An install applied by ArgoCD (or another tool that renders with `helm template`
and never reads the cluster) while the chart still rendered its generated
credentials got new ones on every hard refresh or manifest-cache expiry: external
installs before 3.7, saas installs before 3.10, and hybrid installs without
`global.secrets.generator.enabled: true`. `ntctl doctor` reports it as NT-DR-025.
Fix it in this order.

1. **Stop the rotation.** Upgrade to 3.10 or later (external, saas), or set
   `global.secrets.generator.enabled: true` (hybrid). The generator adopts the
   values in use at that moment and never renders them again.
2. **Issue again what was signed with an earlier value.** The upgrade cannot
   bring back a key that already changed, so anything issued before the last
   rotation stays rejected:
   - saas: each private TrustGate and TrustGuard instance's config-sync and
     enrolment tokens (rotate them in the console), and the CA bundle every
     remote data plane trusts (`scripts/export-controlplane-ca.sh`, applied in
     each data-plane cluster);
   - tokens customers hold with no expiry (SDK, Discover and red-team tokens);
     generate them again and redeploy the clients that use them.
3. **Enter again what was encrypted with an earlier value**, which can no longer
   be read: TrustGate's MCP upstream connections (each user reconnects) and the
   registry and auth secrets saved in it; TrustGuard's hook, firewall and plugin
   secrets; the console's SSO and email settings; AlertEngine integrations.

Short-lived tokens (service, firewall, M2M and telemetry tokens) and console
sessions recover on their own.

### Secret not found

```bash
kubectl get secret <secret-name> -n neuraltrust
kubectl get secrets -n neuraltrust
kubectl get secret <secret-name> -n neuraltrust -o yaml
```

### Wrong secret key

```bash
kubectl patch secret <secret-name> -n neuraltrust \
  --type='json' \
  -p='[{"op": "replace", "path": "/data/<key>", "value": "<base64-encoded-value>"}]'
```

### Secret format issues

When creating secrets manually:

- URL-encode passwords in `DATABASE_URL`
- Base64-encode all values in Kubernetes secrets
- Avoid trailing newlines or whitespace
