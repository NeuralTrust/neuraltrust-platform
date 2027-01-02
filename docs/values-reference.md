<!-- Generated from values.yaml by scripts/generate-values-schema.rb. Do not edit. -->
# Values reference

Every key in [`values.yaml`](../values.yaml), with its default. Set only what you
change: start from one of the [values examples](../README.md#values-examples).

## `global`

| Key | Default | Description |
|---|---|---|
| `global.platform` | `""` | Cloud / Kubernetes flavour: "aws" \| "gcp" \| "azure" \| "openshift" \| "kubernetes". Empty detects it: "gcp" when the cluster serves GKE's BackendConfig API (helm install/upgrade, Argo CD and Flux pass the cluster's APIs), otherwise "kubernetes". An offline `helm template` sees no cluster, so set "gcp" explicitly when rendering for GKE that way.<br>Accepts `"aws"`, `"gcp"`, `"azure"`, `"openshift"`, `"kubernetes"`. |
| `global.deploymentMode` | `"hybrid"` | "hybrid" (default) → data planes in-cluster; control planes hosted. "external" → control + data planes + in-cluster analytics (no DataAgent). "saas" → everything external renders, plus DataBridge, the ClickStack ingest gateway and DataCore in hybrid residency, so this cluster can serve data planes that live somewhere else. Happy path: set global.domain only (UI hosts + hybrid dial names). Override with controlPlane.domain for split-DNS.<br>"dedicated" → one TrustGate or TrustGuard data plane for a single instance, in a cluster that already runs its control plane, Redis and collector (one release per instance, usually from a controller). No DataAgent, no Postgres: the cluster's Redis (global.redis.host) and collector (global.clickstack.endpoint), the plane's own hosts, and SERVER_SECRET_KEY from global.platformSecret.existingSecret. See values-dedicated.yaml.example.<br>Accepts `"hybrid"`, `"external"`, `"saas"`, `"dedicated"`. |
| `global.saasRegion` | `"eu"` | Which NeuralTrust SaaS the hybrid control-plane traffic goes to: "eu" (default) → \*.neuraltrust.ai<br>"us" → \*.us.neuraltrust.ai (Americas)<br>Drives config-sync, DataBridge enrolment and ClickStack telemetry together. Any other value is rejected at render. Inert in external mode. The config-sync token and DataAgent enrolment token must be issued by that same region; per-endpoint overrides below still win when set.<br>Accepts `"eu"`, `"us"`. |
| `global.domain` | `"neuraltrust.ai"` | Base domain used for URL generation (&lt;hostPrefix>.&lt;domain>). |
| `global.imageRegistry` | `""` | Global registry mirror; empty = per-component defaults |
| `global.imageRegistryScope` | `""` | "all" also moves the OTel collector images onto imageRegistry. Unset keeps them on the default registry, as before.<br>Accepts `"all"`. |
| `global.imagePullSecrets` | `[]` | Optional global pull-secret list. Accepts names or {name:} maps. A "none" element suppresses pull secrets entirely (IAM / Workload Identity clusters). |
| `global.autoGenerateSecrets` | `true` |  |
| `global.preserveExistingSecrets` | `false` |  |
| `global.storageClass` | `""` | StorageClass of every volume the chart creates, unless the component sets its own. Existing ClickHouse, PostgreSQL and watchdog volumes keep their class. |
| `global.inheritStorageClass` | `true` | false: ClickHouse, PostgreSQL and the watchdog ignore the key above. Needed when Argo CD manages an install that set it before they read it (docs/encryption-at-rest.md, "Change an existing install"). |
| `global.nodeSelector` | `{}` |  |
| `global.tolerations` | `[]` |  |
| `global.affinity` | `{}` | Merged underneath any per-component affinity |
| `global.datastorePriorityClassName` | `""` | Name of an existing PriorityClass for the in-cluster PostgreSQL, ClickHouse and Redis pods, so an upgrade that recreates them cannot lose their memory to other pods. Create the class first. See docs/sizing.md, "Protect the in-cluster datastores during upgrades". |
| `global.hostAliases` | `[]` | Extra /etc/hosts entries (list of {ip, hostnames}) for pods that support it. Today that is the Firewall gateway only. See docs/firewall-decision.md. |
| `global.podLabels` | `{}` | Labels and annotations added to every pod the chart renders (Deployments, StatefulSets, Jobs, CronJobs), never to a selector. A component's own podLabels / podAnnotations override these key by key; `jobs` applies on top to Job pods only. See docs/pod-metadata.md. |
| `global.podAnnotations` | `{}` |  |

### `global.controlPlane`

| Key | Default | Description |
|---|---|---|
| `global.controlPlane.domain` | `""` | Bare DNS suffix, no scheme/port/path. On hybrid: replaces saasRegion for every outbound leg. On saas: optional override of global.domain when dial names differ from UI hosts (split-DNS). databridge.&lt;domain>:443<br>https://telemetry.&lt;domain> &lt;product>-configsync.&lt;domain>:443<br>Leave empty on hybrid to use NeuralTrust SaaS per saasRegion. Leave empty on saas to use global.domain. |
| `global.controlPlane.loadBalancerScheme` | `"internal"` | L4 LoadBalancer scheme for DataBridge southbound + config-sync expose, saas only. Applied as each cloud's annotation (AWS NLB scheme, AKS azure-load-balancer-internal, GKE load-balancer-type); local Service annotations layer on top.<br>internal — private hybrid reachability (default) internet-facing — data planes over the public internet<br>Accepts `"internal"`, `"internet-facing"`. |
| `global.controlPlane.databridgeAddr` | `""` | When Route53 / private DNS for \*.&lt;domain> is missing, dial the load balancer hostname directly and keep domain for TLS SNI. host:port; bare host gets :443. Empty → derived from domain / saasRegion. |
| `global.controlPlane.configSyncAddr` | `""` | e.g. k8s-….elb.amazonaws.com:443 (single product only; 2+ products fail the render) |
| `global.controlPlane.telemetryUrl` | `""` | e.g. https://k8s-….elb.amazonaws.com  (OTLP/HTTP base) |
| `global.controlPlane.caSecretName` | `""` | Secret (key ca.crt) holding the control-plane CA bundle. One name wires all three dial legs. Empty → system roots (NeuralTrust SaaS). Produce with scripts/export-controlplane-ca.sh on the central cluster. |

### `global.superadmin`

External-only bootstrap admin for control-plane-app. Ignored in hybrid (app does not render). Prefer existingSecret (avoids Helm release history); inline email+password is the escape hatch when both are non-empty.

| Key | Default | Description |
|---|---|---|
| `global.superadmin.email` | `""` |  |
| `global.superadmin.password` | `""` |  |
| `global.superadmin.existingSecret.name` | `""` |  |
| `global.superadmin.existingSecret.emailKey` | `"ONPREM_SUPERADMIN_EMAIL"` |  |
| `global.superadmin.existingSecret.passwordKey` | `"ONPREM_SUPERADMIN_PASSWORD"` |  |

### `global.email`

Outbound platform email (control-plane-app is the only sender). The app instantiates one transport, selected by provider. Leaving provider on "resend" with no credentials keeps email off; the app logs and skips.

| Key | Default | Description |
|---|---|---|
| `global.email.provider` | `"resend"` | resend \| ses \| smtp<br>Accepts `"resend"`, `"ses"`, `"smtp"`. |
| `global.email.from` | `""` | "From" address. Empty falls back to the legacy controlPlane.secrets.resendAlertSender, then to the app's own default. |
| `global.email.replyTo` | `""` | Optional Reply-To header. |
| `global.email.existingSecret` | | Reference an operator-managed Secret instead of the inline credentials below, so nothing lands in Helm release history. |
| `global.email.existingSecret.name` | `""` |  |
| `global.email.existingSecret.resendApiKeyKey` | `"RESEND_API_KEY"` |  |
| `global.email.existingSecret.smtpPasswordKey` | `"SMTP_PASSWORD"` |  |
| `global.email.existingSecret.sesAccessKeyIdKey` | `"SES_ACCESS_KEY_ID"` |  |
| `global.email.existingSecret.sesSecretAccessKeyKey` | `"SES_SECRET_ACCESS_KEY"` |  |
| `global.email.resend.apiKey` | `""` | Falls back to controlPlane.secrets.resendApiKey when empty. |
| `global.email.ses.region` | `""` | Required when provider is ses. Independent of global.aws.region so SES can live in a different region than the cluster. |
| `global.email.ses.accessKeyId` | `""` | Leave both empty to use the pod's IAM role (IRSA / instance profile). Setting them overrides the SDK credential chain for every AWS call in the pod, including Postgres IAM auth. |
| `global.email.ses.secretAccessKey` | `""` |  |
| `global.email.smtp.host` | `""` | host and port are required when provider is smtp. |
| `global.email.smtp.port` | `587` |  |
| `global.email.smtp.secure` | `true` | false sends without TLS; anything else is treated as secure by the app. |
| `global.email.smtp.user` | `""` | Omit user/password for an unauthenticated relay. |
| `global.email.smtp.password` | `""` |  |

### `global.products`

Product selection. Every flag is left unset on purpose, because unset means opposite things per mode for trustgate and trustguard: hybrid — opt-in: a product deploys only when set to true. external / saas — opt-out: both deploy unless set to false, e.g. trustgate: false for a TrustGuard-only install. dataPlane (data-plane-api, the TrustTest red-teaming and evaluation API) is opt-in in every mode: it deploys only with dataPlane: true. TrustTest may change or be removed in a future release. The console reads runtime activity from DataCore, not data-plane-api. Firewall follows TrustGuard (see firewall below).

| Key | Default | Description |
|---|---|---|
| `global.products.trustgate` | unset |  |
| `global.products.trustguard` | unset |  |
| `global.products.dataPlane` | unset |  |

### `global.firewall`

Where TrustGuard (and TrustGate complexity scoring) reach the firewall. Unset, in every mode: the NeuralTrust-hosted firewall. TrustGuard then needs its FIREWALL_JWT in trustguard.firewall.jwtExistingSecret (or .jwt): hybrid takes it from app.neuraltrust.ai, external and saas ask NeuralTrust for it. TrustGate's own token (agentgateway.firewall) is optional. deploy: true runs the firewall in this cluster instead. deploy: false with baseURL and the firewall's JWT_SECRET (existingSecret or global.platformSecret) points both at a firewall you run yourself. Hosted endpoints, also over Private Service Connect (VALUES_SCENARIOS.md): https://firewall.neuraltrust.ai (EU), https://firewall.us.neuraltrust.ai (US).

| Key | Default | Description |
|---|---|---|
| `global.firewall.baseURL` | `""` | firewall you run, e.g. http://firewall.&lt;namespace>.svc.cluster.local |
| `global.firewall.existingSecret.name` | `""` | Secret in this namespace holding that firewall's JWT_SECRET |
| `global.firewall.existingSecret.key` | `"JWT_SECRET"` |  |
| `global.firewall.deploy` | unset | true runs the firewall in this cluster.<br>Accepts `true`, `false`. |

### `global.v2`

v2 knobs: shared client_credentials pair AgentGateway presents to TrustGuard. Both sides read the same Secret so id/secret stay in sync. Rendered only with both products on, unless the secret or name is set here.

| Key | Default | Description |
|---|---|---|
| `global.v2.trustguardClientId` | `"agentgateway-platform"` |  |
| `global.v2.trustguardClientSecret` | `""` | Auto-generated when empty (global.autoGenerateSecrets) |
| `global.v2.trustguardClientSecretName` | `""` |  |

### `global.telemetry`

Hybrid raw-telemetry destination. local (default) keeps payloads in Postgres.

| Key | Default | Description |
|---|---|---|
| `global.telemetry.raw` | `"local"` | Accepts `"local"`. |
| `global.telemetry.rawRetention` | `""` | How long TrustGate and TrustGuard keep raw records in that Postgres store; older rows are deleted hourly. Empty keeps 90 days. Whole hours ("4320h" is 180 days), or "0" to keep every record. Only applies with raw: local. |

### `global.clickstack`

Hybrid product OTLP: apps → local clickstack-egress-collector (DataAgent enrolment). No direct authToken. Air-gapped → deploymentMode=external. Ignored in external (in-cluster clickstack-otel-collector → ClickHouse). dedicated: endpoint is the OTLP/HTTP base URL of the cluster's collector.

| Key | Default | Description |
|---|---|---|
| `global.clickstack.endpoint` | `""` |  |
| `global.clickstack.protocol` | `""` |  |
| `global.clickstack.insecure` | `false` |  |
| `global.clickstack.egress.fullnameOverride` | `""` | ClusterIP Service name (default clickstack-egress-collector). Products, watchdog and NO_PROXY follow it. nameOverride is read as a fallback. |
| `global.clickstack.egress.clientId` | `"otlp-egress"` | non-secret oauth2client placeholder |
| `global.clickstack.egress.clientSecret` | `"unused"` | non-secret oauth2client placeholder (broker ignores it) |
| `global.clickstack.egress.endpoint` | `""` | OTLP/HTTP base; default https://telemetry.neuraltrust.ai |
| `global.clickstack.egress.listenHost` | `"::"` | Sidecar bind host. Override to "0.0.0.0" only for IPv4-only kernels. |
| `global.clickstack.egress.tlsCaSecretName` | `""` | Secret (key ca.crt) holding the CA bundle that signs the endpoint above. Empty trusts the system roots. Set it when the telemetry endpoint belongs to a customer-owned control plane presenting a private or chart-generated certificate. The collector reads its trust store from config, not from global.customCaCert, so that setting alone does not cover this hop. When set (or when global.controlPlane.caSecretName expands here), the exporter keeps system roots by default — telemetry is often publicly signed while DataBridge/config-sync use the chart CA. |
| `global.clickstack.egress.tlsIncludeSystemCaCerts` | `true` | When tlsCaSecretName / caSecretName is active, also trust system roots (otelcol include_system_ca_certs_pool). false = closed private-PKI only. |
| `global.clickstack.egress.image.repository` | `"europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/opentelemetry-collector-contrib"` |  |
| `global.clickstack.egress.image.tag` | set by each release |  |
| `global.clickstack.egress.image.pullPolicy` | `"IfNotPresent"` |  |
| `global.clickstack.egress.resources` | `{}` |  |

### `global.secrets`

A hook Job creates every generated credential in the cluster once, into `platform-secrets`, so `helm template` (ArgoCD, Flux) can never rotate one. auto: on for external, saas and dedicated, except a `helm upgrade` of a release that predates it, which keeps working as before; true opts that one in (adopting the live values), and is how a hybrid install turns it on (set it under ArgoCD; the Job runs the control-plane app image); false turns it off.<br>See SECRETS.md.

| Key | Default | Description |
|---|---|---|
| `global.secrets.generator.enabled` | `"auto"` | Accepts `"auto"`, `true`, `false`. |

### `global.preflight`

Opt-in check before an install or upgrade with plain Helm, Flux or Argo CD (a PreSync hook there). A Job checks, from inside the cluster, that the pods can reach what the release dials outside it (config sync, DataBridge, telemetry, through global.proxy and the control-plane CA), and reach and log in to the PostgreSQL, Redis and ClickHouse it does not run itself. A failure stops the install or upgrade before anything changes and says which step failed: `kubectl logs job/neuraltrust-platform-preflight`. ntctl runs the same checks itself, so there is no need for this with ntctl. A password kept in a Secret the release creates is checked from the next upgrade on: on a first install that Secret does not exist yet.

| Key | Default | Description |
|---|---|---|
| `global.preflight.enabled` | `false` |  |
| `global.preflight.image` | | The ntctl image, from global.imageRegistry when set. |
| `global.preflight.image.repository` | `"europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/ntctl"` |  |
| `global.preflight.image.tag` | set by each release |  |
| `global.preflight.image.pullPolicy` | `"IfNotPresent"` |  |
| `global.preflight.timeout` | `180` | Seconds the Job may run, image pull included. |

### `global.platformSecret`

Shared platform Secret (`platform-secrets`) — one home for every cross-service application credential (service-to-service JWT secrets, the app auth secret, encryption keys). Replaces the hand-duplicated per-service copies that used to drift apart and cause silent auth failures.

| Key | Default | Description |
|---|---|---|
| `global.platformSecret.enabled` | `true` | false ⇒ every consumer keeps referencing its legacy per-service Secret. Also implied by preserveExistingSecrets, where the operator owns them. |
| `global.platformSecret.existingSecret` | | Point consumers at a Secret you manage instead. Must carry the logical key names listed in SECRETS.md. |
| `global.platformSecret.existingSecret.name` | `""` |  |
| `global.platformSecret.values` | `{}` | Pin individual credentials, keyed by logical name. Highest precedence. e.g. values: { CONTROL_PLANE_JWT_SECRET: "..." }<br>Supply these via --set or a values file kept out of git; never commit real credentials. For committed config use existingSecret.name above, or External Secrets. Pin the target of an alias, not the alias itself (ENROLMENT_INTROSPECTION_TOKEN, not DATACORE_SERVICE_TOKEN) — the chart rejects the latter. |

### `global.controlPlaneTokenSigning`

Dedicated signing key for control-plane-api tokens (CONTROL_PLANE_TOKEN_SIGNING_KEY), separate from CONTROL_PLANE_JWT_SECRET. When on, control-plane-api also verifies tokens signed with it, which must carry iss, aud and exp. The app, and the watchdog's usage export, sign their tokens with it. Legacy tokens keep working, because control-plane-api still accepts them. Do not use it with a control-plane-api older than v1.31.10: once the app has the key, it stops signing with CONTROL_PLANE_JWT_SECRET, and an older control-plane-api rejects what it signs. Older app and watchdog images ignore the key.<br>External mode only: in hybrid, control-plane-api runs elsewhere, so a key generated here would match nothing. Point the watchdog at the hosted key with watchdog.usageExport.controlPlaneTokenSigningKey instead.

| Key | Default | Description |
|---|---|---|
| `global.controlPlaneTokenSigning.enabled` | `"auto"` | auto: on for a new install and for `helm template` (Argo CD); a `helm upgrade` keeps what the release has. true: on. false: off.<br>Accepts `"auto"`, `true`, `false`. |
| `global.controlPlaneTokenSigning.allowedIssuers` | `"app,watchdog"` | Values control-plane-api accepts in `iss` (comma-separated). |

### `global.mcpOAuth`

MCP OAuth. The control-plane app acts as the authorization server and TrustGate as a pre-registered confidential client; the chart gives both sides the same client secret from `platform-secrets`, so the pair cannot drift. external mode only — hybrid has no control-plane app (it uses the hosted platform), so enabling this in hybrid fails at render time rather than wiring a login that cannot complete.

| Key | Default | Description |
|---|---|---|
| `global.mcpOAuth.enabled` | `null` | Unset ⇒ on in external, off in hybrid. A signing key is always available because generateSigningKey below creates one when nothing else provides it, so the feature needs no operator action. true ⇒ required. The render fails when no signing key is available, which can only happen with generateSigningKey: false and no key of yours. false ⇒ never. With no client id the app answers 503 on the OAuth routes.<br>Accepts `true`, `false`. |
| `global.mcpOAuth.generateSigningKey` | `true` | Generate the RS256 signing key in-cluster on first install, via a hook Job that reuses the app image this chart already deploys — no extra image to mirror or scan. Skipped as soon as you supply a key of your own. Set false to own the key yourself; MCP OAuth then stays off until you do. |
| `global.mcpOAuth.clientId` | `"trustgate"` | Client id TrustGate presents. Both sides must agree. |
| `global.mcpOAuth.issuer` | `""` | Full issuer URL, e.g. "https://app.example.com/api/mcp/oauth". Empty ⇒ derived from global.domain. Set it explicitly whenever the app is not served from app.&lt;global.domain>, since the client resolves JWKS through this URL and a wrong host fails only at request time. |
| `global.mcpOAuth.audience` | `"neuraltrust-mcp"` | Audience TrustGate validates the `aud` claim against. This default matches what the app mints, which is a compiled-in constant it does NOT read from the environment — so changing this configures only one side and TrustGate will reject every token the app issues. Leave it alone unless the app gains a matching setting. |
| `global.mcpOAuth.scopes` | `""` | Comma-separated scopes TrustGate requires on the token. Client-side only, as with audience above. Empty ⇒ none required. |
| `global.mcpOAuth.allowedRedirectHosts` | `""` | Comma-separated callback origins, e.g. "https://\*.mcp.example.com". Empty ⇒ https://\*.mcp.&lt;global.domain>. Do not widen this to bare "https://": an empty allowlist makes the app accept a callback on ANY https origin, so the chart refuses to enable MCP OAuth when neither this nor global.domain is set. |

### `global.agentgatewayM2m`

AgentGateway Admin API machine credentials. Automation exchanges a long-lived client_id/client_secret for a short-lived admin token at POST /api/gateway/oauth/token on the app. The app signs with an RSA private key; TrustGate verifies with the matching public key. Optional: leaving the feature off keeps console JWTs working and disables the Credentials tab.

| Key | Default | Description |
|---|---|---|
| `global.agentgatewayM2m.enabled` | `null` | Unset ⇒ on in external/saas when a key pair is available (generated by default). Always off in hybrid.<br>true ⇒ required. The render fails when no key pair is available, which needs generateKeys: false and no keys of yours.<br>false ⇒ never. The Credentials tab stays disabled; console JWTs still work.<br>Accepts `true`, `false`. |
| `global.agentgatewayM2m.generateKeys` | `true` | Generate the RSA PKCS#8 private key and matching public key in-cluster on first install, via a hook Job that reuses the app image. Skipped as soon as you supply a pair of your own. Set false to own the keys yourself. |
| `global.agentgatewayM2m.issuer` | `""` | iss stamped on tokens and verified by TrustGate. Empty ⇒ the app's public origin (https://app.&lt;global.domain>). Set it whenever the app is not served from that host — the two sides must be identical, character for character. |
| `global.agentgatewayM2m.audience` | `"trustgate-admin"` | aud on both sides. Leave at the default unless you change TrustGate too. |
| `global.agentgatewayM2m.keyId` | `""` | kid stamped on tokens. Only needed while two keys are live during rotation. |
| `global.agentgatewayM2m.maxTokenTtl` | `"15m"` | Ceiling TrustGate accepts on a token's own exp-iat. Tokens above it 401. |
| `global.agentgatewayM2m.publicKeys` | `""` | TrustGate's verifying keys: a single-line base64-encoded public PEM, or a JSON array of {kid,pem} during rotation. Empty when generateKeys is on — the Job writes the matching public half next to the private key. Required the moment you pin AGENTGATEWAY_M2M_PRIVATE_KEY yourself, because the chart cannot derive a public key from a value it does not parse. |

### `global.postgresql`

Shared PostgreSQL (v2 hybrid + external control-plane). Hybrid: every service (AgentGateway, TrustGuard, DataAgent, data-plane-api) connects to ONE shared database via the `postgresql-secrets` Secret rendered from this block.<br>External: `deploy` still gates the in-cluster Postgres Deployment, and this block (plus control-plane-api overlays) feeds the shared `postgresql-secrets` used by control-plane-api/app. Runtime services keep their own per-service `*.database` identities. Set `deploy: false` and `host`/credentials (or existingSecret) for a hosted instance. Application migrations own tables; there is no chart-managed schema init.

| Key | Default | Description |
|---|---|---|
| `global.postgresql.deploy` | `true` |  |
| `global.postgresql.host` | `""` | Empty + deploy=true resolves to the in-cluster "control-plane-postgresql" Service |
| `global.postgresql.port` | `5432` |  |
| `global.postgresql.user` | `"neuraltrust"` |  |
| `global.postgresql.database` | `"neuraltrust"` |  |
| `global.postgresql.password` | `""` | Empty auto-generates and stores it in postgresql-secrets |
| `global.postgresql.sslMode` | `"prefer"` | Accepts `"prefer"`, `"require"`, `"verify-ca"`, `"verify-full"`. |
| `global.postgresql.connectionLimit` | `15` | Prisma pool size baked into the generated DSN. Multiplies with app replicas against the server's max_connections — lower it when many services share one Postgres, or when replica counts go up. |
| `global.postgresql.authMode` | `"password"` | authMode: password \| iam (external Postgres only; ignored when deploy=true). awsRegion is required for IAM token minting on control-plane api/app, and in hybrid reaches the gateways, DataAgents and data-plane-api as AWS_REGION. Hybrid IAM needs sslMode require/verify-ca/verify-full; DataAgent floor v0.8.0, data-plane-api floor v1.60.0.<br>Accepts `"password"`, `"iam"`. |
| `global.postgresql.awsRegion` | `""` |  |
| `global.postgresql.azureScope` | `""` | Entra ID scope requested for the Postgres token, when the token provider is Azure (see global.azureIdentity). Empty uses the public-cloud default, https://ossrdbms-aad.database.windows.net/.default — override only for sovereign clouds (Azure Government, Azure China). |
| `global.postgresql.existingSecret` | | Naming a Secret here hands it to you wholesale: the chart injects it with envFrom and cannot rename its keys, so use the variable names your services read. Leave empty to let the chart write the canonical POSTGRES_\* family and rename per service (see SECRETS.md). |
| `global.postgresql.existingSecret.name` | `""` |  |
| `global.postgresql.passwordSecret` | | The control-plane role's password, owned by a Secret you created. The chart then leaves `POSTGRES_PASSWORD` out of postgresql-secrets and injects yours by reference wherever it is read, so no credential passes through values or release history. Unlike `existingSecret` above, the chart still writes every other key. Available in both external and hybrid. |
| `global.postgresql.passwordSecret.name` | `""` | Empty ⇒ the chart owns the password (inline or generated) |
| `global.postgresql.passwordSecret.key` | `""` | Empty ⇒ "POSTGRES_PASSWORD" |
| `global.postgresql.bootstrapJob` | | Bootstrap Job for the chart's own PostgreSQL. The container image creates exactly one role and one database (user/database above), which is all hybrid needs — every hybrid service shares that pair. External mode gives each service its own database and its own migrations, so the Job creates and grants those roles too, taking each password from the Secret the service itself reads. Idempotent, and it never runs against a managed instance: setting `host` or authMode=iam stops it rendering at all. This is not the retired initJob key, whose mode=enabled did reach managed instances: an overlay still carrying that one is ignored rather than obeyed. |
| `global.postgresql.bootstrapJob.enabled` | `true` |  |
| `global.postgresql.bootstrapJob.resources` | `{}` | Empty → 100m/64Mi requests, 500m/128Mi limits |
| `global.postgresql.managedBootstrap` | | Opt-in bootstrap for a PostgreSQL the chart does not run (deploy: false, or host set). A post-install/post-upgrade Job logs in with an admin login you provide and creates, idempotently, each service's role and database with the password that service reads, plus the extensions the services need. Off by default: on a managed instance roles are usually the DBA's. Password auth only; IAM and Entra principals come from your cloud tooling. |
| `global.postgresql.managedBootstrap.enabled` | `false` |  |
| `global.postgresql.managedBootstrap.adminSecret.name` | `""` | Required when enabled: a Secret holding the admin login |
| `global.postgresql.managedBootstrap.adminSecret.usernameKey` | `"username"` |  |
| `global.postgresql.managedBootstrap.adminSecret.passwordKey` | `"password"` |  |
| `global.postgresql.managedBootstrap.adminDatabase` | `"postgres"` | Database the admin connects to |
| `global.postgresql.managedBootstrap.extensions` | `["pgcrypto"]` |  |
| `global.postgresql.image` | | In-cluster PostgreSQL Deployment image/resources/persistence knobs. |
| `global.postgresql.image.repository` | `"europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/postgres"` |  |
| `global.postgresql.image.tag` | set by each release |  |
| `global.postgresql.image.pullPolicy` | `"IfNotPresent"` |  |
| `global.postgresql.image.imagePullSecrets` | `[]` | Empty → global.imagePullSecrets → chart default gcr-secret. ["none"] suppresses. |
| `global.postgresql.resources.requests.memory` | `"2Gi"` |  |
| `global.postgresql.resources.requests.cpu` | `"500m"` |  |
| `global.postgresql.resources.limits.memory` | `"4Gi"` |  |
| `global.postgresql.resources.limits.cpu` | `"2000m"` |  |
| `global.postgresql.persistence.enabled` | `true` |  |
| `global.postgresql.persistence.size` | `"10Gi"` |  |
| `global.postgresql.persistence.storageClass` | `""` |  |
| `global.postgresql.persistence.preserveOnDelete` | `true` |  |
| `global.postgresql.service.type` | `"ClusterIP"` |  |
| `global.postgresql.service.port` | `5432` |  |
| `global.postgresql.schemaPreflight` | | Read-only check, before any workload starts, that the console's and TrustGuard's roles can create their schemas in a PostgreSQL you provision. |
| `global.postgresql.schemaPreflight.enabled` | unset | auto: first install and helm template; true: every install and upgrade; false: never.<br>Accepts `"auto"`, `true`, `false`. |
| `global.postgresql.schemaPreflight.resources` | unset | Empty: 50m/32Mi requests, 250m/64Mi limits. |

### `global.redis`

Shared Redis (v2 hybrid).

| Key | Default | Description |
|---|---|---|
| `global.redis.deploy` | `true` |  |
| `global.redis.host` | `""` | Empty + deploy=true resolves to the in-cluster "redis" Service |
| `global.redis.port` | `6379` |  |
| `global.redis.password` | `""` |  |
| `global.redis.username` | `""` |  |
| `global.redis.tls` | `""` |  |
| `global.redis.authMode` | `"password"` | The three keys below apply to a Redis you run (deploy: false). authMode: password \| iam. iam with global.gcpIdentity has TrustGate, TrustGuard and data-plane-api send a Google access token as the AUTH password (REDIS_LOGIN=gcp): Memorystore for Redis Cluster or Valkey with IAM auth. Needs tls "true"; the service accounts need roles/redis.dbConnectionUser.<br>Accepts `"password"`, `"iam"`. |
| `global.redis.cluster` | `false` | true for a Redis Cluster (Memorystore for Redis Cluster): a cluster client seeded from host:port, the discovery endpoint. Database 0 only. |
| `global.redis.caSecret` | | Secret holding the server's CA bundle (PEM) when no public CA signs its certificate, e.g. Memorystore's per-instance CA:<br>gcloud redis clusters get-cluster-certificate-authority &lt;cluster> |
| `global.redis.caSecret.name` | `""` |  |
| `global.redis.caSecret.key` | `"ca.pem"` |  |
| `global.redis.existingSecret.name` | `""` |  |
| `global.redis.existingSecret.keys.host` | `"REDIS_HOST"` |  |
| `global.redis.existingSecret.keys.port` | `"REDIS_PORT"` |  |
| `global.redis.existingSecret.keys.password` | `"REDIS_PASSWORD"` |  |
| `global.redis.existingSecret.keys.username` | `"REDIS_USERNAME"` |  |
| `global.redis.existingSecret.keys.tls` | `"REDIS_TLS"` |  |

### `global.clickhouse`

Shared ClickHouse connection. Every consumer -- DataCore, AlertEngine api+worker, the ClickStack collector, data-plane-api and watchdog -- resolves through here, so a managed / external ClickHouse is named once.

| Key | Default | Description |
|---|---|---|
| `global.clickhouse.host` | `""` |  |
| `global.clickhouse.httpPort` | `""` | HTTP interface (data-plane-api, ClickStack collector). |
| `global.clickhouse.nativePort` | `""` | Native protocol (DataCore, AlertEngine, watchdog). A managed endpoint that only speaks HTTPS still needs this set, usually to the same TLS port. |
| `global.clickhouse.user` | `""` |  |
| `global.clickhouse.tls` | `""` | true when the endpoint requires TLS (true / false, or the strings "true" / "false"). Renders as CLICKHOUSE_TLS for DataCore and CLICKHOUSE_SECURE for AlertEngine -- one key, both names -- and as https:// for the collector. |
| `global.clickhouse.existingSecret` | | Secret holding the ClickHouse password. Defaults to the in-cluster `clickhouse` subchart's Secret. |
| `global.clickhouse.existingSecret.name` | `""` |  |
| `global.clickhouse.existingSecret.key` | `""` |  |

### `global.security`

| Key | Default | Description |
|---|---|---|
| `global.security.allowInsecureImages` | `true` | Bitnami charts require this |

### `global.jobs`

| Key | Default | Description |
|---|---|---|
| `global.jobs.podLabels` | `{}` |  |
| `global.jobs.podAnnotations` | `{}` |  |

### `global.highAvailability`

Availability posture for every workload. Per-component podDisruptionBudget / topologySpreadConstraints / affinity keys override it.

| Key | Default | Description |
|---|---|---|
| `global.highAvailability.topologySpread` | | Spread replicas over zones, then nodes. ScheduleAnyway is a preference, not a requirement, so it never blocks scheduling on a single-zone or single-node cluster. |
| `global.highAvailability.topologySpread.enabled` | `true` |  |
| `global.highAvailability.topologySpread.maxSkew` | `1` |  |
| `global.highAvailability.topologySpread.whenUnsatisfiable` | `"ScheduleAnyway"` |  |
| `global.highAvailability.topologySpread.topologyKeys` | `["topology.kubernetes.io/zone","kubernetes.io/hostname"]` |  |
| `global.highAvailability.podDisruptionBudget` | | Protect every component from voluntary disruption in one switch. A budget only renders where replicas > 1, so single-replica installs are untouched and node drains keep working. |
| `global.highAvailability.podDisruptionBudget.enabled` | `false` |  |
| `global.highAvailability.podDisruptionBudget.maxUnavailable` | `1` |  |

### `global.proxy`

Corporate egress proxy for every workload that calls out (SSO, LLM providers, NeuralTrust SaaS). noProxy is added to the chart's own in-cluster hosts, never replaces them; Node workloads are switched to the proxy automatically. For a TLS-inspecting proxy, also set customCaCert.

| Key | Default | Description |
|---|---|---|
| `global.proxy.enabled` | `false` |  |
| `global.proxy.httpProxy` | `""` | e.g. http://proxy.corp.example:8080 |
| `global.proxy.httpsProxy` | `""` |  |
| `global.proxy.noProxy` | `"localhost,127.0.0.1,::1,.cluster.local,.svc"` |  |

### `global.customCaCert`

A CA to trust besides the public roots, for outbound TLS. A Secret in the release namespace that holds it as PEM, under `key`.

| Key | Default | Description |
|---|---|---|
| `global.customCaCert.enabled` | `false` |  |
| `global.customCaCert.secretName` | `""` |  |
| `global.customCaCert.key` | `"ca.crt"` |  |
| `global.customCaCert.mountPath` | `"/etc/ssl/certs/custom-ca.crt"` |  |

### `global.irsa`

| Key | Default | Description |
|---|---|---|
| `global.irsa.roleArn` | `""` |  |
| `global.irsa.applyGlobally` | `false` |  |

### `global.azureIdentity`

Azure Entra ID identity for token-authenticated Postgres (hybrid). This block is what selects Entra as the token provider: with `method` empty nothing renders and `global.postgresql.authMode: iam` keeps resolving to AWS exactly as before, so an install that never sets it is unchanged.

| Key | Default | Description |
|---|---|---|
| `global.azureIdentity.method` | `""` | "" \| workload-identity \| managed-identity \| service-principal<br>Accepts `"workload-identity"`, `"managed-identity"`, `"service-principal"`. |
| `global.azureIdentity.clientId` | `""` |  |
| `global.azureIdentity.tenantId` | `""` |  |
| `global.azureIdentity.applyGlobally` | `false` | true ⇒ annotate every chart ServiceAccount |
| `global.azureIdentity.clientSecret` | | service-principal only; never inline the secret |
| `global.azureIdentity.clientSecret.name` | `""` |  |
| `global.azureIdentity.clientSecret.key` | `"AZURE_CLIENT_SECRET"` |  |

### `global.gcpIdentity`

GCP IAM identity for token-authenticated Postgres (Cloud SQL, AlloyDB), in every deployment mode. Like azureIdentity, setting `method` is what selects GCP as the token provider under global.postgresql.authMode: iam; empty changes nothing.

| Key | Default | Description |
|---|---|---|
| `global.gcpIdentity.method` | `""` | "" \| workload-identity<br>Accepts `"workload-identity"`. |
| `global.gcpIdentity.serviceAccount` | `""` | Google service account email, for applyGlobally |
| `global.gcpIdentity.applyGlobally` | `false` | true ⇒ annotate every chart ServiceAccount |

### `global.psc`

| Key | Default | Description |
|---|---|---|
| `global.psc.negNames` | `{}` |  |

### `global.ingress`

| Key | Default | Description |
|---|---|---|
| `global.ingress.provider` | `""` | "" (from global.platform) \| aws \| gcp \| azure \| openshift \| none \| gateway-api<br>Accepts `"aws"`, `"gcp"`, `"azure"`, `"openshift"`, `"none"`, `"gateway-api"`. |
| `global.ingress.className` | `""` |  |
| `global.ingress.annotations` | `{}` |  |
| `global.ingress.gatewayApi` | | provider: gateway-api renders an HTTPRoute (gateway.networking.k8s.io/v1) for every host an Ingress would get, attached to an existing Gateway, and no Ingress. The Gateway, its listeners and TLS are the cluster's: its allowedRoutes must admit this namespace. |
| `global.ingress.gatewayApi.parentRefs` | `[]` | e.g. [{name: internal, namespace: gateway-system, sectionName: https}] |
| `global.ingress.gatewayApi.timeouts` | `{}` | HTTPRoute rule timeouts, e.g. {request: 300s}; empty = implementation default |
| `global.ingress.tls.autoGenerate` | `true` |  |
| `global.ingress.tls.secretName` | `"neuraltrust-ingress-tls"` |  |
| `global.ingress.tls.commonName` | `"neuraltrust.local"` |  |
| `global.ingress.tls.durationDays` | `3650` |  |
| `global.ingress.aws.scheme` | `"internet-facing"` |  |
| `global.ingress.aws.targetType` | `"ip"` |  |
| `global.ingress.aws.groupName` | `"neuraltrust"` |  |
| `global.ingress.aws.certificateArn` | `""` |  |
| `global.ingress.aws.sslRedirect` | `"443"` |  |
| `global.ingress.aws.wafAclArn` | `""` |  |
| `global.ingress.aws.additionalAnnotations` | `{}` |  |
| `global.ingress.gcp.staticIpName` | `""` |  |
| `global.ingress.gcp.managedCertificates` | `""` |  |
| `global.ingress.gcp.backendConfig` | `""` |  |
| `global.ingress.gcp.sslRedirect` | `false` |  |
| `global.ingress.gcp.neg.enabled` | `true` |  |
| `global.ingress.gcp.additionalAnnotations` | `{}` |  |
| `global.ingress.azure.appGatewayName` | `""` |  |
| `global.ingress.azure.sslCertificate` | `""` |  |
| `global.ingress.azure.sslRedirect` | `false` |  |
| `global.ingress.azure.wafPolicyId` | `""` |  |
| `global.ingress.azure.requestTimeout` | `""` |  |
| `global.ingress.azure.additionalAnnotations` | `{}` |  |

### `global.monitoring`

| Key | Default | Description |
|---|---|---|
| `global.monitoring.enabled` | `false` |  |
| `global.monitoring.additionalLabels` | `{}` |  |
| `global.monitoring.interval` | `"30s"` |  |
| `global.monitoring.alertLabels.team` | `"platform"` |  |

### `global.observability`

| Key | Default | Description |
|---|---|---|
| `global.observability.enabled` | `false` |  |
| `global.observability.tenantId` | `""` |  |
| `global.observability.clusterName` | `""` |  |
| `global.observability.sendLogs` | `false` | The in-cluster collector (enabled: true) keeps everything in your cluster; it has no exporter to NeuralTrust. |
| `global.observability.sendTraces` | `true` |  |
| `global.observability.operationalTelemetry` | `false` | Operational telemetry: AgentGateway's and TrustGuard's own traces and metrics (request rate, errors, latency; no prompt or response payloads). Off unless you opt in. Hybrid sends NeuralTrust only a fixed allowlist of health metrics through the egress collector, which lets support see your gateway's health; the traces stay in the cluster. External keeps all of it in your own clickstack-collector. Recommended while a support case is open; toggle any time with `helm upgrade --reuse-values --set global.observability.operationalTelemetry=true\|false` (pods roll). |
| `global.observability.supportTelemetry` | | Support telemetry: a fixed allowlist of health metrics (request rate, errors, latency and uptime of TrustGate and TrustGuard; no payloads, no tenant or user identifiers) sent to NeuralTrust so support can see your install's health. Off unless you opt in.<br>external / saas: the watchdog sends them, so watchdog.enabled must be true. It authenticates with an enrolment token NeuralTrust issues for your organization and reaches the hosts of `region` only (outbound TCP 443): databridge.neuraltrust.ai and telemetry.neuraltrust.ai, or their .us. hosts. TrustGate's own metrics are turned on in-cluster so the watchdog can read them.<br>hybrid: same as operationalTelemetry: true (the egress collector sends the allowlist with the DataAgent enrolment); region and enrolment are not used.<br>dedicated: no effect. |
| `global.observability.supportTelemetry.enabled` | `false` |  |
| `global.observability.supportTelemetry.region` | `""` | eu or us: where the metrics go. Required when enabled in external/saas.<br>Accepts `"eu"`, `"us"`. |
| `global.observability.supportTelemetry.enrolment.existingSecret` | `""` | Preferred: a Secret you create in the release namespace holding the enrolment token under secretKey. Or set token to have the chart create the Secret (neuraltrust-watchdog-support-telemetry). |
| `global.observability.supportTelemetry.enrolment.secretKey` | `"ENROLMENT_TOKEN"` |  |
| `global.observability.supportTelemetry.enrolment.token` | `""` |  |
| `global.observability.collector.fullnameOverride` | `"otel-collector"` |  |
| `global.observability.collector.endpoint` | `""` | Explicit OTLP destination for control-plane-app, control-plane-api, data-plane-api and firewall. Always wins when set. Empty means "derive" (see autoDiscover), not "off" — empty is what the chart has always shipped, so it cannot also carry an opt-out meaning. |
| `global.observability.collector.autoDiscover` | `true` | With no explicit endpoint, external/saas installs route those four services at the in-release clickstack-collector and mount its bearer token. The console's audit trail travels this path, so leaving it on is what makes Telemetry -> Logs populate. Set false to leave them uninstrumented. Hybrid is unaffected. |
| `global.observability.collector.listenHost` | `"::"` | Bind host for health / OTLP / prometheus exporters. Default "::" dual-stacks on Linux; set "0.0.0.0" only if bindv6only=1 breaks IPv4. |
| `global.observability.collector.image.repository` | `"europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/opentelemetry-collector-contrib"` |  |
| `global.observability.collector.image.tag` | set by each release |  |
| `global.observability.collector.image.pullPolicy` | `"IfNotPresent"` |  |
| `global.observability.collector.imagePullSecret` | `"gcr-secret"` |  |
| `global.observability.collector.replicas` | `1` |  |
| `global.observability.collector.autoscaling.enabled` | `false` |  |
| `global.observability.collector.autoscaling.minReplicas` | `1` |  |
| `global.observability.collector.autoscaling.maxReplicas` | `3` |  |
| `global.observability.collector.autoscaling.targetCPUUtilizationPercentage` | `80` |  |
| `global.observability.collector.autoscaling.targetMemoryUtilizationPercentage` | `90` |  |
| `global.observability.collector.podDisruptionBudget.maxUnavailable` | `1` |  |
| `global.observability.collector.service.type` | `"ClusterIP"` |  |
| `global.observability.collector.resources.requests.cpu` | `"100m"` |  |
| `global.observability.collector.resources.requests.memory` | `"256Mi"` |  |
| `global.observability.collector.resources.limits.cpu` | `"1"` |  |
| `global.observability.collector.resources.limits.memory` | `"1Gi"` |  |
| `global.observability.collector.bufferPVC.enabled` | `true` |  |
| `global.observability.collector.bufferPVC.size` | `"2Gi"` |  |
| `global.observability.collector.bufferPVC.storageClass` | `""` |  |
| `global.observability.collector.podSecurityContext.runAsNonRoot` | `true` |  |
| `global.observability.collector.podSecurityContext.runAsUser` | `10001` |  |
| `global.observability.collector.podSecurityContext.runAsGroup` | `10001` |  |
| `global.observability.collector.podSecurityContext.fsGroup` | `10001` |  |
| `global.observability.collector.podSecurityContext.seccompProfile.type` | `"RuntimeDefault"` |  |
| `global.observability.collector.securityContext.allowPrivilegeEscalation` | `false` |  |
| `global.observability.collector.securityContext.readOnlyRootFilesystem` | `true` |  |
| `global.observability.collector.securityContext.capabilities.drop` | `["ALL"]` |  |
| `global.observability.collector.podAnnotations` | `{}` |  |
| `global.observability.collector.podLabels` | `{}` |  |
| `global.observability.collector.nodeSelector` | `{}` |  |
| `global.observability.collector.tolerations` | `[]` |  |
| `global.observability.collector.affinity` | `{}` |  |
| `global.observability.collector.debug` | `false` |  |
| `global.observability.collector.extraReceivers` | `{}` |  |
| `global.observability.collector.extraProcessors` | `{}` |  |
| `global.observability.collector.extraExporters` | `{}` |  |
| `global.observability.collector.extraServicePipelines` | `{}` |  |
| `global.observability.collector.serviceAccount.create` | `true` |  |
| `global.observability.collector.serviceAccount.name` | `""` |  |
| `global.observability.collector.serviceAccount.annotations` | `{}` |  |
| `global.observability.collector.rbac.create` | `true` |  |
| `global.observability.collector.rbac.clusterScoped` | `true` |  |

## `infrastructure`

Infrastructure toggles.

| Key | Default | Description |
|---|---|---|
| `infrastructure.clickhouse` | | In-cluster ClickHouse: external mode only. Set deploy=false for hosted CH, and name the endpoint under `global.clickhouse`. |
| `infrastructure.clickhouse.deploy` | `true` |  |
| `infrastructure.clickhouse.external` | | Deprecated and unread: use `global.clickhouse`. Setting `external.host` with no endpoint configured there fails the render. Kept so an existing values.yaml still installs. |
| `infrastructure.clickhouse.external.host` | `""` |  |
| `infrastructure.clickhouse.external.port` | `""` |  |
| `infrastructure.clickhouse.external.user` | `""` |  |
| `infrastructure.clickhouse.external.password` | `""` |  |
| `infrastructure.clickhouse.external.database` | `""` |  |
| `infrastructure.clickhouse.external.secretName` | `""` |  |
| `infrastructure.clickhouse.external.secretKey` | `""` |  |
| `infrastructure.redis` | | In-cluster Redis Deployment knobs. host/port/password flow through global.redis; the block below controls how the in-cluster Redis renders. |
| `infrastructure.redis.image.repository` | `"europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/redis-stack-server"` |  |
| `infrastructure.redis.image.tag` | set by each release |  |
| `infrastructure.redis.image.pullPolicy` | `"IfNotPresent"` |  |
| `infrastructure.redis.port` | `6379` |  |
| `infrastructure.redis.resources.requests.cpu` | `"100m"` |  |
| `infrastructure.redis.resources.requests.memory` | `"128Mi"` |  |
| `infrastructure.redis.resources.limits.cpu` | `"500m"` |  |
| `infrastructure.redis.resources.limits.memory` | `"512Mi"` |  |
| `infrastructure.redis.persistence.enabled` | `false` |  |
| `infrastructure.redis.persistence.size` | `"2Gi"` |  |
| `infrastructure.redis.persistence.storageClass` | `""` |  |
| `infrastructure.redis.nodeSelector` | `{}` |  |
| `infrastructure.redis.tolerations` | `[]` |  |

## `clickhouse`

ClickHouse subchart values (rendered only in v2 external).

| Key | Default | Description |
|---|---|---|
| `clickhouse.securityHardening` | `true` |  |
| `clickhouse.fullnameOverride` | `"clickhouse"` |  |
| `clickhouse.replicas` | `1` |  |
| `clickhouse.image.repository` | `"europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/clickhouse-server"` |  |
| `clickhouse.image.tag` | set by each release | Keep below 26.12: from that version the image has no shell, and the containers that wait for, migrate and back up ClickHouse run shell scripts. |
| `clickhouse.image.pullPolicy` | `"IfNotPresent"` |  |
| `clickhouse.global.imagePullSecrets` | `[]` |  |
| `clickhouse.auth.username` | `"neuraltrust"` |  |
| `clickhouse.auth.password` | `""` |  |
| `clickhouse.auth.existingSecret` | `""` |  |
| `clickhouse.auth.existingSecretKey` | `"admin-password"` |  |
| `clickhouse.auth.database` | `"neuraltrust"` |  |
| `clickhouse.persistence.enabled` | `true` |  |
| `clickhouse.persistence.size` | `"50Gi"` | Set before the first install: Kubernetes does not let a StatefulSet's volume size change afterwards, so a later change fails the upgrade. 50Gi suits evaluation; size production from README-EXTERNAL.md ("Sizing the ClickHouse volume"). |
| `clickhouse.persistence.storageClass` | `""` |  |
| `clickhouse.nodeSelector` | `{}` |  |
| `clickhouse.tolerations` | `[]` |  |
| `clickhouse.affinity` | `{}` |  |
| `clickhouse.resources.requests.memory` | `"4Gi"` |  |
| `clickhouse.resources.requests.cpu` | `1` |  |
| `clickhouse.resources.limits.memory` | `"8Gi"` |  |
| `clickhouse.resources.limits.cpu` | `4` |  |
| `clickhouse.logLevel` | `"fatal"` |  |
| `clickhouse.listenHost` | `"::"` |  |
| `clickhouse.systemLogs` | | Retention for ClickHouse's own diagnostic tables (system.query_log, system.metric_log, ...). Without it they grow until the volume is full. Kept logs are deleted after ttlDays; the noisiest ones are turned off. Changing this restarts clickhouse-0. ClickHouse keeps the tables it had before a change (as system.&lt;name>_0, ...) and the tables of logs turned off: drop them yourself (README-EXTERNAL.md, "ClickHouse system logs"). enabled: false keeps ClickHouse's defaults: every log on, no expiry. |
| `clickhouse.systemLogs.enabled` | `true` |  |
| `clickhouse.systemLogs.ttlDays` | `7` |  |
| `clickhouse.systemLogs.disabled` | `["trace_log","text_log","opentelemetry_span_log","processors_profile_log","query_metric_log","query_thread_log"]` |  |
| `clickhouse.extraConfig` | `""` | Raw server configuration, mounted as config.d/zz-extra.xml. One &lt;clickhouse> document; it loads after the chart's files, so it can override them. |
| `clickhouse.backup.enabled` | `false` |  |
| `clickhouse.backup.schedule` | `"0 2 * * *"` |  |
| `clickhouse.backup.database` | `""` |  |
| `clickhouse.backup.storage.type` | `"s3"` | Accepts `"s3"`, `"azblob"`. |
| `clickhouse.backup.storage.s3.endpoint` | `""` |  |
| `clickhouse.backup.storage.s3.accessKeyId` | `""` |  |
| `clickhouse.backup.storage.s3.secretAccessKey` | `""` |  |
| `clickhouse.backup.storage.s3.existingSecret` | `""` |  |
| `clickhouse.backup.storage.s3.existingSecretKeyAccessKeyId` | `"access-key-id"` |  |
| `clickhouse.backup.storage.s3.existingSecretKeySecretAccessKey` | `"secret-access-key"` |  |
| `clickhouse.backup.storage.azblob.connectionString` | `""` |  |
| `clickhouse.backup.storage.azblob.container` | `""` |  |
| `clickhouse.backup.storage.azblob.path` | `"clickhouse-backups/"` |  |
| `clickhouse.backup.storage.azblob.existingSecret` | `""` |  |
| `clickhouse.backup.storage.azblob.existingSecretKeyConnectionString` | `"connection-string"` |  |
| `clickhouse.backup.image.repository` | `""` |  |
| `clickhouse.backup.image.tag` | `""` |  |
| `clickhouse.backup.image.pullPolicy` | `"IfNotPresent"` |  |
| `clickhouse.backup.serviceAccount.create` | `false` |  |
| `clickhouse.backup.serviceAccount.name` | `""` |  |
| `clickhouse.backup.serviceAccount.annotations` | `{}` |  |
| `clickhouse.backup.resources.requests.cpu` | `"200m"` |  |
| `clickhouse.backup.resources.requests.memory` | `"256Mi"` |  |
| `clickhouse.backup.resources.limits.cpu` | `"500m"` |  |
| `clickhouse.backup.resources.limits.memory` | `"512Mi"` |  |
| `clickhouse.backup.successfulJobsHistoryLimit` | `3` |  |
| `clickhouse.backup.failedJobsHistoryLimit` | `3` |  |
| `clickhouse.backup.nodeSelector` | `{}` |  |
| `clickhouse.backup.tolerations` | `[]` |  |
| `clickhouse.backup.affinity` | `{}` |  |

## `control-plane-api`

Control-plane split (v2 external only).<br>Both charts share the umbrella-owned `control-plane` ServiceAccount and `control-plane-secrets` Secret (templates/control-plane/). Component config lives inside each chart's own root.

| Key | Default | Description |
|---|---|---|
| `control-plane-api.controlPlane.serviceAccount.create` | `true` |  |
| `control-plane-api.controlPlane.serviceAccount.name` | `"control-plane"` |  |
| `control-plane-api.controlPlane.serviceAccount.annotations` | `{}` |  |
| `control-plane-api.controlPlane.secrets.controlPlaneJWTSecret` | `""` |  |
| `control-plane-api.controlPlane.secrets.authSecret` | `""` |  |
| `control-plane-api.controlPlane.secrets.openaiApiKey` | `""` |  |
| `control-plane-api.controlPlane.secrets.resendApiKey` | `""` |  |
| `control-plane-api.controlPlane.secrets.resendAlertSender` | `""` | Outbound "from" address; the app reads it as SENDER. |
| `control-plane-api.controlPlane.secrets.resendReplyTo` | `""` | Optional Reply-To header on platform emails (REPLY_TO_EMAIL). |
| `control-plane-api.controlPlane.secrets.firewallJwtSecret` | `""` |  |
| `control-plane-api.controlPlane.components.api.enabled` | `true` |  |
| `control-plane-api.controlPlane.components.api.host` | `""` |  |
| `control-plane-api.controlPlane.components.api.hostPrefix` | `"api"` |  |
| `control-plane-api.controlPlane.components.api.service.type` | `"ClusterIP"` |  |
| `control-plane-api.controlPlane.components.api.ingress.enabled` | `true` |  |
| `control-plane-api.controlPlane.components.api.ingress.className` | `""` |  |
| `control-plane-api.controlPlane.components.api.ingress.annotations` | `{}` |  |
| `control-plane-api.controlPlane.components.api.ingress.tls.enabled` | `true` |  |
| `control-plane-api.controlPlane.components.api.ingress.tls.secretName` | `""` |  |
| `control-plane-api.controlPlane.components.api.replicas` | `2` |  |
| `control-plane-api.controlPlane.components.api.image.repository` | `"europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/control-plane-api"` |  |
| `control-plane-api.controlPlane.components.api.image.tag` | set by each release |  |
| `control-plane-api.controlPlane.components.api.image.pullPolicy` | `"IfNotPresent"` |  |
| `control-plane-api.controlPlane.components.api.config.controlPlaneApiUrl` | `""` |  |
| `control-plane-api.controlPlane.components.api.config.dataPlaneApiUrl` | `""` |  |
| `control-plane-api.controlPlane.components.api.resources.requests.memory` | `"1Gi"` |  |
| `control-plane-api.controlPlane.components.api.resources.requests.cpu` | `"1000m"` |  |
| `control-plane-api.controlPlane.components.api.resources.limits.memory` | `"2Gi"` |  |
| `control-plane-api.controlPlane.components.api.resources.limits.cpu` | `"2000m"` |  |
| `control-plane-api.controlPlane.components.api.autoscaling.enabled` | `false` |  |
| `control-plane-api.controlPlane.components.api.autoscaling.minReplicas` | `1` |  |
| `control-plane-api.controlPlane.components.api.autoscaling.maxReplicas` | `10` |  |
| `control-plane-api.controlPlane.components.api.autoscaling.targetCPUUtilizationPercentage` | `80` |  |
| `control-plane-api.controlPlane.components.api.autoscaling.targetMemoryUtilizationPercentage` | `90` |  |
| `control-plane-api.controlPlane.components.api.podDisruptionBudget.maxUnavailable` | `1` |  |
| `control-plane-api.controlPlane.components.api.extraEnv` | `[]` |  |
| `control-plane-api.controlPlane.components.api.extraEnvFrom` | `[]` |  |
| `control-plane-api.controlPlane.components.postgresql` | | Per-service Postgres wiring for v2 external. Ignored in hybrid. |
| `control-plane-api.controlPlane.components.postgresql.authMode` | `"password"` | IAM requires IRSA + awsRegion; the Python API uses POSTGRES_CONNECTION_TYPE=aurora (emitted into postgresql-secrets).<br>Accepts `"password"`, `"iam"`. |
| `control-plane-api.controlPlane.components.postgresql.awsRegion` | `""` | Required when authMode=iam → AWS_REGION (or set global.postgresql.awsRegion) |
| `control-plane-api.controlPlane.components.postgresql.secrets.name` | `"postgresql-secrets"` |  |
| `control-plane-api.controlPlane.components.postgresql.secrets.user` | `"neuraltrust"` |  |
| `control-plane-api.controlPlane.components.postgresql.secrets.password` | `""` |  |
| `control-plane-api.controlPlane.components.postgresql.secrets.database` | `"neuraltrust"` |  |
| `control-plane-api.controlPlane.components.postgresql.secrets.host` | `"control-plane-postgresql"` |  |
| `control-plane-api.controlPlane.components.postgresql.secrets.port` | `"5432"` |  |
| `control-plane-api.imagePullSecrets` | unset | Pull secrets for this chart only. Unset follows global.imagePullSecrets, then gcr-secret. |

## `control-plane-app`

Console (v2 external only).

| Key | Default | Description |
|---|---|---|
| `control-plane-app.controlPlane.serviceAccount.create` | `true` |  |
| `control-plane-app.controlPlane.serviceAccount.name` | `"control-plane"` |  |
| `control-plane-app.controlPlane.serviceAccount.annotations` | `{}` |  |
| `control-plane-app.controlPlane.components.app.enabled` | `true` |  |
| `control-plane-app.controlPlane.components.app.host` | `""` |  |
| `control-plane-app.controlPlane.components.app.hostPrefix` | `"app"` |  |
| `control-plane-app.controlPlane.components.app.hostname` | `"::"` |  |
| `control-plane-app.controlPlane.components.app.secondaryHost` | `""` |  |
| `control-plane-app.controlPlane.components.app.service.type` | `"ClusterIP"` |  |
| `control-plane-app.controlPlane.components.app.ingress.enabled` | `true` |  |
| `control-plane-app.controlPlane.components.app.ingress.className` | `""` |  |
| `control-plane-app.controlPlane.components.app.ingress.annotations` | `{}` |  |
| `control-plane-app.controlPlane.components.app.ingress.tls.enabled` | `true` |  |
| `control-plane-app.controlPlane.components.app.ingress.tls.secretName` | `""` |  |
| `control-plane-app.controlPlane.components.app.replicas` | `2` |  |
| `control-plane-app.controlPlane.components.app.image.repository` | `"europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/app"` |  |
| `control-plane-app.controlPlane.components.app.image.tag` | set by each release |  |
| `control-plane-app.controlPlane.components.app.image.pullPolicy` | `"IfNotPresent"` |  |
| `control-plane-app.controlPlane.components.app.config.nodeEnv` | `"production"` |  |
| `control-plane-app.controlPlane.components.app.config.port` | `3000` |  |
| `control-plane-app.controlPlane.components.app.config.controlPlaneApiUrl` | `""` |  |
| `control-plane-app.controlPlane.components.app.config.dataPlaneApiUrl` | `""` |  |
| `control-plane-app.controlPlane.components.app.config.appUrl` | `""` |  |
| `control-plane-app.controlPlane.components.app.config.nextAuthUrl` | `""` |  |
| `control-plane-app.controlPlane.components.app.config.firewallApiUrl` | `""` |  |
| `control-plane-app.controlPlane.components.app.config.authEmailForceEnv` | `"true"` | Prefer platform env email (SES/SMTP/Resend) over per-org DB config. Default true because this chart only renders in external mode. |
| `control-plane-app.controlPlane.components.app.config.agentgatewayUrl` | `""` |  |
| `control-plane-app.controlPlane.components.app.config.agentgatewayProxyUrl` | `""` |  |
| `control-plane-app.controlPlane.components.app.config.trustguardUrl` | `""` |  |
| `control-plane-app.controlPlane.components.app.config.trustguardPublicUrl` | `""` | Customer-facing TrustGuard origin used in collector, WAF and SDK setup snippets. The console refuses to print in-cluster hosts there, so trustguardUrl cannot serve this purpose. Empty => derived as https://trustguard.&lt;global.domain>, matching the trustguard chart's data-plane ingress; set explicitly when that host differs. |
| `control-plane-app.controlPlane.components.app.config.datacoreUrl` | `""` |  |
| `control-plane-app.controlPlane.components.app.config.datacoreMetricsEnabled` | `"true"` |  |
| `control-plane-app.controlPlane.components.app.config.alertEngineApiUrl` | `""` |  |
| `control-plane-app.controlPlane.components.app.config.modelScannerApiUrl` | `""` |  |
| `control-plane-app.controlPlane.components.app.config.openaiModel` | `"gpt-4o-mini"` |  |
| `control-plane-app.controlPlane.components.app.resources.requests.memory` | `"512Mi"` |  |
| `control-plane-app.controlPlane.components.app.resources.requests.cpu` | `"250m"` |  |
| `control-plane-app.controlPlane.components.app.resources.limits.memory` | `"1Gi"` |  |
| `control-plane-app.controlPlane.components.app.resources.limits.cpu` | `"500m"` |  |
| `control-plane-app.controlPlane.components.app.maxUnavailable` | `0` | Surge before retire; preStopSleepSeconds lets the ingress drain. |
| `control-plane-app.controlPlane.components.app.maxSurge` | `1` |  |
| `control-plane-app.controlPlane.components.app.preStopSleepSeconds` | `15` |  |
| `control-plane-app.controlPlane.components.app.initContainer.resources.requests.memory` | `"512Mi"` |  |
| `control-plane-app.controlPlane.components.app.initContainer.resources.requests.cpu` | `"250m"` |  |
| `control-plane-app.controlPlane.components.app.initContainer.resources.limits.memory` | `"1Gi"` |  |
| `control-plane-app.controlPlane.components.app.initContainer.resources.limits.cpu` | `"500m"` |  |
| `control-plane-app.controlPlane.components.app.autoscaling.enabled` | `false` |  |
| `control-plane-app.controlPlane.components.app.autoscaling.minReplicas` | `1` |  |
| `control-plane-app.controlPlane.components.app.autoscaling.maxReplicas` | `10` |  |
| `control-plane-app.controlPlane.components.app.autoscaling.targetCPUUtilizationPercentage` | `80` |  |
| `control-plane-app.controlPlane.components.app.autoscaling.targetMemoryUtilizationPercentage` | `90` |  |
| `control-plane-app.controlPlane.components.app.podDisruptionBudget.maxUnavailable` | `1` |  |
| `control-plane-app.controlPlane.components.app.extraEnv` | `[]` |  |
| `control-plane-app.controlPlane.components.app.extraEnvFrom` | `[]` |  |
| `control-plane-app.controlPlane.components.postgresql` | | Per-service Postgres wiring for v2 external. |
| `control-plane-app.controlPlane.components.postgresql.authMode` | `"password"` | IAM requires IRSA + awsRegion; the Next.js app uses POSTGRES_AUTH_MODE=iam and mints a token for Prisma migrate.<br>Accepts `"password"`, `"iam"`. |
| `control-plane-app.controlPlane.components.postgresql.awsRegion` | `""` | Required when authMode=iam → AWS_REGION (or set global.postgresql.awsRegion) |
| `control-plane-app.controlPlane.components.postgresql.secrets.name` | `"postgresql-secrets"` |  |
| `control-plane-app.controlPlane.components.postgresql.secrets.user` | `"neuraltrust"` |  |
| `control-plane-app.controlPlane.components.postgresql.secrets.password` | `""` |  |
| `control-plane-app.controlPlane.components.postgresql.secrets.database` | `"neuraltrust"` |  |
| `control-plane-app.controlPlane.components.postgresql.secrets.host` | `"control-plane-postgresql"` |  |
| `control-plane-app.controlPlane.components.postgresql.secrets.port` | `"5432"` |  |
| `control-plane-app.imagePullSecrets` | unset | Pull secrets for this chart only. Unset follows global.imagePullSecrets, then gcr-secret. |

## `agentgateway`

TrustGate (commercial name for AgentGateway): admin + proxy/MCP. Image repo stays agentgateway for now; K8s names stay agentgateway-\*.

Every other key of this subchart is in [`charts/agentgateway/values.yaml`](../charts/agentgateway/values.yaml).

| Key | Default | Description |
|---|---|---|
| `agentgateway.image.tag` | set by each release |  |
| `agentgateway.database` | | Empty host/port/sslMode/username/tls inherit from global.postgresql / global.redis, then fall back to the in-cluster Services. Set them here only to point this one service somewhere else. |
| `agentgateway.database.sslMode` | `""` | Empty ⇒ global.postgresql.sslMode (default "prefer"); "require" forces TLS on hosted DBs |
| `agentgateway.database.iamAuth` | unset | Token login for this service. Unset follows global.postgresql.authMode.<br>Accepts `true`, `false`. |
| `agentgateway.redis` | | Redis connection (in-cluster or managed). |
| `agentgateway.redis.host` | `""` | Empty ⇒ global.redis.host, else the in-cluster redis Service |
| `agentgateway.redis.iamAuth` | `false` | IAM (e.g. AWS ElastiCache) Redis auth. When true, emits REDIS_LOGIN=aws + REDIS_IAM_AUTH and omits REDIS_PASSWORD. Requires username + tls + cacheName (and awsServerless=true for ElastiCache Serverless). Needs an IRSA role with elasticache:Connect. false = password. |
| `agentgateway.trustguard.baseURL` | `""` | Empty ⇒ stable in-cluster TrustGuard Service when global.products.trustguard=true. Omitted entirely when Guard is off. |
| `agentgateway.dataagent` | | Per-product DataAgent (hybrid). Nested so product overlays mix via -f. Identity (tenant_id / instance_id) comes from the enrolment JWT only. |
| `agentgateway.dataagent.enrolment.token` | `""` |  |
| `agentgateway.dataagent.enrolment.existingSecret.name` | `""` |  |
| `agentgateway.dataagent.enrolment.existingSecret.key` | `"ENROLMENT_TOKEN"` |  |
| `agentgateway.dataagent.existingSecret.name` | `""` |  |

## `trustguard`

TrustGuard: control-plane + data-plane (/v1/evaluate).

Every other key of this subchart is in [`charts/trustguard/values.yaml`](../charts/trustguard/values.yaml).

| Key | Default | Description |
|---|---|---|
| `trustguard.image.tag` | set by each release |  |
| `trustguard.database` | | Empty host/port/sslMode/username/tls inherit from global.postgresql / global.redis, then fall back to the in-cluster Services. |
| `trustguard.database.sslMode` | `""` | Empty ⇒ global.postgresql.sslMode (default "prefer"); "require" forces TLS on hosted DBs |
| `trustguard.database.iamAuth` | unset | Token login for this service. Unset follows global.postgresql.authMode.<br>Accepts `true`, `false`. |
| `trustguard.redis.host` | `""` | Empty ⇒ global.redis.host, else the in-cluster redis Service |
| `trustguard.redis.iamAuth` | `false` | IAM (e.g. AWS ElastiCache) Redis auth. When true, emits REDIS_LOGIN=aws + REDIS_IAM_AUTH and omits REDIS_PASSWORD. Requires username + tls + cacheName (and awsServerless=true for ElastiCache Serverless). Needs an IRSA role with elasticache:Connect. false = password. |
| `trustguard.dataagent.enrolment.token` | `""` |  |
| `trustguard.dataagent.enrolment.existingSecret.name` | `""` |  |
| `trustguard.dataagent.enrolment.existingSecret.key` | `"ENROLMENT_TOKEN"` |  |
| `trustguard.dataagent.existingSecret.name` | `""` |  |

## `dataagent`

Shared DataAgent defaults. Per-product enrolment lives only under agentgateway.dataagent / trustguard.dataagent.

Every other key of this subchart is in [`charts/dataagent/values.yaml`](../charts/dataagent/values.yaml).

| Key | Default | Description |
|---|---|---|
| `dataagent.image.tag` | set by each release |  |
| `dataagent.databridge.addr` | `""` | Empty derives from global.saasRegion (databridge.&lt;saas domain>:443). |
| `dataagent.databridge.serverName` | `""` |  |
| `dataagent.database` | | Empty inherits global.postgresql, then control-plane-postgresql:5432. |
| `dataagent.database.sslMode` | `""` | Empty ⇒ global.postgresql.sslMode (default "prefer"); "require" forces TLS on hosted DBs |

## `datacore`

DataCore (v2 external only): residency API over local ClickHouse + Postgres (deployment metadata). Own `datacore` database/role — not the hybrid shared `global.postgresql` block.

Every other key of this subchart is in [`charts/datacore/values.yaml`](../charts/datacore/values.yaml).

| Key | Default | Description |
|---|---|---|
| `datacore.image.tag` | set by each release |  |
| `datacore.database` | | Empty inherits global.postgresql, then control-plane-postgresql:5432. name/user stay per-service: external gives each service its own role+DB. |
| `datacore.database.host` | `""` | Empty ⇒ global.postgresql.host, else the in-cluster control-plane-postgresql Service |
| `datacore.database.port` | `""` | Empty ⇒ global.postgresql.port, else 5432 |
| `datacore.database.name` | `"datacore"` |  |
| `datacore.database.user` | `"datacore"` |  |
| `datacore.database.sslMode` | `""` | Empty ⇒ global.postgresql.sslMode (default "prefer"); "require" forces TLS on hosted DBs |
| `datacore.database.iamAuth` | unset | Token login for this service. Unset follows global.postgresql.authMode.<br>Accepts `true`, `false`. |
| `datacore.clickhouse` | | Empty host/nativePort/user/tls inherit global.clickhouse, then the in-cluster default. The two database names stay per-consumer on purpose: event tables live in `default`, the OTLP landing DB is `otel`. |
| `datacore.clickhouse.host` | `""` |  |
| `datacore.clickhouse.nativePort` | `""` |  |
| `datacore.clickhouse.database` | `"default"` | DataCore tables/MVs (built-in ClickHouse DB; no create needed) |
| `datacore.clickhouse.otelDatabase` | `"otel"` | DB where clickstack-otel-collector writes otel_logs |

## `databridge`

DataBridge (v2 saas only): brokers data planes running outside this cluster. HA by default (replicas=2 + peer headless). Singleton: databridge.replicas: 1. Ignored in hybrid and external.

Every other key of this subchart is in [`charts/databridge/values.yaml`](../charts/databridge/values.yaml).

| Key | Default | Description |
|---|---|---|
| `databridge.image.tag` | set by each release |  |
| `databridge.replicas` | `2` | HA by default. A DataAgent's stream lives in one pod's memory; peer forwarding lets any replica answer by asking siblings over the headless Service. Singleton escape hatch: set replicas: 1 (forces discovery off). |
| `databridge.peers` | | Peer forwarding. Effective mode:<br>replicas >= 2 → headless (default); explicit discovery=off fails the render replicas &lt; 2 → off (singleton; peer Service / POD_IP omitted) |
| `databridge.peers.discovery` | `"headless"` |  |
| `databridge.auth.mode` | `"introspect"` | introspect (default) or jwt. "token" and "dev" are refused in saas mode: both let any enrolled data plane assert its own tenant.<br>Accepts `"introspect"`, `"jwt"`. |
| `databridge.tls` | | Agents dial this Service over TLS (no ingress). Default autoGenerate mints a self-signed CA; export with scripts/export-controlplane-ca.sh. BYO: existingSecret or certManager. |
| `databridge.tls.existingSecret` | `""` | A kubernetes.io/tls Secret you created (tls.crt + tls.key). This is the production path: agents in other clusters verify what this listener presents against their own trust store, so the certificate has to come from a CA they already trust. |
| `databridge.tls.autoGenerate` | `true` | Happy path: mint a self-signed CA + keypair when existingSecret is empty and cert-manager is off. Export the CA with scripts/export-controlplane-ca.sh (or set global.controlPlane.caSecretName on hybrid planes). BYO: existingSecret or certManager.enabled. Explicit autoGenerate: false without either source fails render. |
| `databridge.tls.certManager` | | Or have cert-manager issue one. Ignored when existingSecret is set. |
| `databridge.tls.certManager.enabled` | `false` |  |
| `databridge.tls.certManager.issuerRef.name` | `""` |  |
| `databridge.service.southbound` | | L4 passthrough. Empty annotations ⇒ AWS NLB from global.controlPlane.loadBalancerScheme (internal). |
| `databridge.service.southbound.type` | `"LoadBalancer"` | Public L4 passthrough. Empty annotations ⇒ AWS NLB defaults from global.controlPlane.loadBalancerScheme (internal). Override annotations or scheme when data planes reach you over the public internet. |
| `databridge.service.southbound.annotations` | `{}` |  |
| `databridge.service.southbound.loadBalancerSourceRanges` | `[]` | Narrow the public surface to the egress ranges of your data-plane clusters. Empty means the whole internet can open a TCP connection (authentication still applies). |

## `clickstack-ingest-gateway`

ClickStack ingest gateway (v2 saas only): public OTLP door for data planes in other clusters. Verifies a DataCore-signed RS256 JWT per batch, stamps the tenant from the verified claim, forwards to clickstack-collector below.

Every other key of this subchart is in [`charts/clickstack-ingest-gateway/values.yaml`](../charts/clickstack-ingest-gateway/values.yaml).

| Key | Default | Description |
|---|---|---|
| `clickstack-ingest-gateway.image` | | Same upstream contrib collector as global.observability.collector and global.clickstack.egress, served from the NeuralTrust mirror. Bump all three together. |
| `clickstack-ingest-gateway.image.tag` | set by each release |  |
| `clickstack-ingest-gateway.ingress` | | Exposed at telemetry.&lt;global.controlPlane.domain> — same host hybrid egress sidecars dial. Ingress is ON by default (product path). Inherits global.ingress like app/api (shared ALB + ACM). Disable only if you must hide the public door: ingress.enabled=false. |
| `clickstack-ingest-gateway.ingress.enabled` | `true` |  |
| `clickstack-ingest-gateway.ingress.className` | `""` |  |
| `clickstack-ingest-gateway.ingress.annotations` | `{}` |  |
| `clickstack-ingest-gateway.ingress.tls.enabled` | `true` |  |
| `clickstack-ingest-gateway.ingress.tls.secretName` | `""` | A kubernetes.io/tls Secret you created, or one cert-manager writes via an annotation above. Empty + ACM/managed cert on global.ingress ⇒ controller terminates TLS (no secretName). Empty without cloud TLS ⇒ shared neuraltrust-ingress-tls (same as other HTTP ingresses), unless autoGenerate. |
| `clickstack-ingest-gateway.ingress.tls.autoGenerate` | `false` | Mint a self-signed CA and leaf for the host above, for a control plane reached over a private network. Remote data planes must then trust the CA via global.clickstack.egress.tlsCaSecretName / global.controlPlane.caSecretName. |

## `clickstack-otel-collector`

ClickStack OTel collector (v2 external only): OTLP-to-ClickHouse pipeline.

Every other key of this subchart is in [`charts/clickstack-otel-collector/values.yaml`](../charts/clickstack-otel-collector/values.yaml).

| Key | Default | Description |
|---|---|---|
| `clickstack-otel-collector.image.tag` | set by each release |  |
| `clickstack-otel-collector.image.repository` | `"europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/clickstack-otel-collector"` |  |
| `clickstack-otel-collector.clickhouse` | | Empty endpoint is composed from global.clickhouse (scheme follows global.clickhouse.tls), then http://clickhouse:8123. Set it explicitly to override for this consumer only. |
| `clickstack-otel-collector.clickhouse.endpoint` | `""` | Empty is composed from global.clickhouse (host + httpPort, scheme from global.clickhouse.tls), then http://clickhouse:8123. |
| `clickstack-otel-collector.clickhouse.database` | `"otel"` |  |

## `alertengine`

AlertEngine (v2 external only): detection rules over ClickHouse telemetry.

Every other key of this subchart is in [`charts/alertengine/values.yaml`](../charts/alertengine/values.yaml).

| Key | Default | Description |
|---|---|---|
| `alertengine.enabled` | `true` | AlertEngine subchart.<br>Renders ONLY when global.deploymentMode=external.<br>One Go image, two runtimes:<br>api (args ["api"]) → HTTP :8085, consumed in-cluster by the app BFF worker (args ["worker"]) → rule evaluation + SIEM forwarding loops (health :8086) Requires its own Postgres database ("alertengine", separate migrations) and read access to ClickHouse (event source written by clickstack-otel-collector). |
| `alertengine.image.tag` | set by each release |  |
| `alertengine.database` | | Empty inherits global.postgresql, then control-plane-postgresql:5432. name/user stay per-service: external gives each service its own role+DB. |
| `alertengine.database.host` | `""` | Empty ⇒ global.postgresql.host, else the in-cluster control-plane-postgresql Service |
| `alertengine.database.port` | `""` | Empty ⇒ global.postgresql.port, else 5432 |
| `alertengine.database.name` | `"alertengine"` |  |
| `alertengine.database.user` | `"alertengine"` |  |
| `alertengine.database.sslMode` | `""` | Empty ⇒ global.postgresql.sslMode (default "prefer"); "require" forces TLS on hosted DBs |
| `alertengine.database.iamAuth` | unset | Token login for this service. Unset follows global.postgresql.authMode.<br>Accepts `true`, `false`. |
| `alertengine.clickhouse` | | Empty host/nativePort/username/secure inherit global.clickhouse. |
| `alertengine.clickhouse.host` | `""` |  |
| `alertengine.clickhouse.nativePort` | `""` |  |
| `alertengine.clickhouse.database` | `"default"` | Event tables live in `default`; `otel` is the OTLP landing DB only. |
| `alertengine.clickhouse.username` | `""` |  |
| `alertengine.clickhouse.secure` | `""` |  |

## `data-plane-api`

data-plane-api (analytics / evaluation API).

| Key | Default | Description |
|---|---|---|
| `data-plane-api.securityHardening` | `true` |  |
| `data-plane-api.dataPlane.enabled` | `true` |  |
| `data-plane-api.dataPlane.serviceAccount.create` | `true` |  |
| `data-plane-api.dataPlane.serviceAccount.name` | `"data-plane"` |  |
| `data-plane-api.dataPlane.serviceAccount.annotations` | `{}` |  |
| `data-plane-api.dataPlane.secrets.openaiApiKeySecretName` | `"openai-secrets"` | Selected by name and read with optional secretKeyRefs, so an absent Secret leaves the variable unset rather than blocking the pod. The chart does not create these; pre-create the ones you need. |
| `data-plane-api.dataPlane.secrets.resendApiKeySecretName` | `"resend-secrets"` |  |
| `data-plane-api.dataPlane.secrets.dataPlaneJWTSecretName` | `""` | Empty ⇒ the shared platform Secret (see global.platformSecret). Set this to read the data-plane JWT from a Secret you manage instead. Unlike the two above, these refs are NOT optional: whatever you point this at must carry both DATA_PLANE_JWT_SECRET and REDIS_URL, or the api pod stops at CreateContainerConfigError. |
| `data-plane-api.dataPlane.secrets.dataPlaneJWTSecret` | `""` | Operator pin for the shared DATA_PLANE_JWT_SECRET. Empty ⇒ resolved from the shared platform Secret. |
| `data-plane-api.dataPlane.components.clickhouse` | | Empty host/port/user inherit global.clickhouse. |
| `data-plane-api.dataPlane.components.clickhouse.enabled` | `true` |  |
| `data-plane-api.dataPlane.components.clickhouse.host` | `""` |  |
| `data-plane-api.dataPlane.components.clickhouse.port` | `""` |  |
| `data-plane-api.dataPlane.components.clickhouse.user` | `""` |  |
| `data-plane-api.dataPlane.components.clickhouse.database` | `"neuraltrust"` |  |
| `data-plane-api.dataPlane.components.clickhouse.existingSecret` | | Empty inherits global.clickhouse.existingSecret, then the in-cluster `clickhouse` Secret / `admin-password`. |
| `data-plane-api.dataPlane.components.clickhouse.existingSecret.name` | `""` |  |
| `data-plane-api.dataPlane.components.clickhouse.existingSecret.key` | `""` |  |
| `data-plane-api.dataPlane.components.clickhouse.auth.username` | `"neuraltrust"` |  |
| `data-plane-api.dataPlane.components.clickhouse.configmap` | | The ClickHouse DDL ships inside the data-plane-api image and is copied into place at startup, so no ConfigMap is rendered. Set a name here only to mount a ConfigMap you manage yourself, carrying the DDL under the init-db.sql key. |
| `data-plane-api.dataPlane.components.clickhouse.configmap.name` | `""` |  |
| `data-plane-api.dataPlane.components.api.enabled` | `true` |  |
| `data-plane-api.dataPlane.components.api.host` | `""` |  |
| `data-plane-api.dataPlane.components.api.hostPrefix` | `"data-plane-api"` |  |
| `data-plane-api.dataPlane.components.api.service.type` | `"ClusterIP"` |  |
| `data-plane-api.dataPlane.components.api.ingress.enabled` | `true` |  |
| `data-plane-api.dataPlane.components.api.ingress.className` | `""` |  |
| `data-plane-api.dataPlane.components.api.ingress.annotations` | `{}` |  |
| `data-plane-api.dataPlane.components.api.ingress.tls.enabled` | `true` |  |
| `data-plane-api.dataPlane.components.api.ingress.tls.secretName` | `""` |  |
| `data-plane-api.dataPlane.components.api.database.backend` | `""` | Empty or auto ⇒ postgres in hybrid, unless clickhouse.host above is an external one; clickhouse in every other mode.<br>Accepts `"postgres"`, `"clickhouse"`, `"auto"`. |
| `data-plane-api.dataPlane.components.api.database.postgresql.host` | `""` |  |
| `data-plane-api.dataPlane.components.api.database.postgresql.port` | `""` |  |
| `data-plane-api.dataPlane.components.api.database.postgresql.user` | `""` |  |
| `data-plane-api.dataPlane.components.api.database.postgresql.database` | `""` |  |
| `data-plane-api.dataPlane.components.api.database.postgresql.schema` | `"public"` |  |
| `data-plane-api.dataPlane.components.api.database.postgresql.sslMode` | `""` | Empty inherits global.postgresql.sslMode while this reads the shared credential (the existingSecret below), else "prefer". An inherited verify-ca/verify-full becomes "require" unless global.customCaCert mounts the server's CA (see SECRETS.md). |
| `data-plane-api.dataPlane.components.api.database.postgresql.existingSecret.name` | `"postgresql-secrets"` |  |
| `data-plane-api.dataPlane.components.api.database.postgresql.existingSecret.keys.host` | `"POSTGRES_HOST"` |  |
| `data-plane-api.dataPlane.components.api.database.postgresql.existingSecret.keys.port` | `"POSTGRES_PORT"` |  |
| `data-plane-api.dataPlane.components.api.database.postgresql.existingSecret.keys.user` | `"POSTGRES_USER"` |  |
| `data-plane-api.dataPlane.components.api.database.postgresql.existingSecret.keys.password` | `"POSTGRES_PASSWORD"` |  |
| `data-plane-api.dataPlane.components.api.database.postgresql.existingSecret.keys.database` | `"POSTGRES_DB"` |  |
| `data-plane-api.dataPlane.components.api.database.postgresql.migration` | | Applies the schema before the API starts, from the API image itself (`python -m src.migrate`) with the API's own environment, so it works under every auth mode the API does, Entra ID included. Set enabled false only to apply the schema out of band.<br>Image floor: data-plane-api v1.54.0 — older images have no src.migrate, and the initContainer fails before the API can start. |
| `data-plane-api.dataPlane.components.api.database.postgresql.migration.enabled` | `true` |  |
| `data-plane-api.dataPlane.components.api.database.postgresql.migration.resources` | `{}` | Empty ⇒ api.initContainerResources, then 250m/256Mi requests and 500m/512Mi limits. A Python process needs more than psql did. |
| `data-plane-api.dataPlane.components.api.image.repository` | `"europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/data-plane-api"` |  |
| `data-plane-api.dataPlane.components.api.image.tag` | set by each release |  |
| `data-plane-api.dataPlane.components.api.image.pullPolicy` | `"IfNotPresent"` |  |
| `data-plane-api.dataPlane.components.api.accessMode` | `"ReadWriteOnce"` |  |
| `data-plane-api.dataPlane.components.api.storage` | `"10Gi"` |  |
| `data-plane-api.dataPlane.components.api.replicas` | `2` |  |
| `data-plane-api.dataPlane.components.api.autoscaling.enabled` | `false` |  |
| `data-plane-api.dataPlane.components.api.autoscaling.minReplicas` | `1` |  |
| `data-plane-api.dataPlane.components.api.autoscaling.maxReplicas` | `10` |  |
| `data-plane-api.dataPlane.components.api.autoscaling.targetCPUUtilizationPercentage` | `80` |  |
| `data-plane-api.dataPlane.components.api.autoscaling.targetMemoryUtilizationPercentage` | `90` |  |
| `data-plane-api.dataPlane.components.api.podDisruptionBudget.maxUnavailable` | `1` |  |
| `data-plane-api.dataPlane.components.api.resources.requests.cpu` | `1` |  |
| `data-plane-api.dataPlane.components.api.resources.requests.memory` | `"3Gi"` |  |
| `data-plane-api.dataPlane.components.api.resources.limits.cpu` | `2` |  |
| `data-plane-api.dataPlane.components.api.resources.limits.memory` | `"6Gi"` |  |
| `data-plane-api.dataPlane.components.api.extraEnv` | `[]` |  |
| `data-plane-api.dataPlane.components.api.extraEnvFrom` | `[]` |  |
| `data-plane-api.dataPlane.components.api.redis.backend` | `""` | Empty ⇒ "redis" |
| `data-plane-api.dataPlane.components.api.redis.host` | `""` | Empty inherits global.redis.host/port, then the in-cluster Service. |
| `data-plane-api.dataPlane.components.api.redis.port` | `""` |  |
| `data-plane-api.dataPlane.components.api.redis.db` | `"0"` |  |
| `data-plane-api.dataPlane.components.api.redis.password` | `""` |  |
| `data-plane-api.dataPlane.components.api.redis.username` | `""` |  |
| `data-plane-api.dataPlane.components.api.redis.tls` | `""` |  |
| `data-plane-api.dataPlane.components.api.redis.existingSecret` | | data-plane-api reads a whole DSN rather than a password, so unlike the other services this hook supplies the assembled REDIS_URL. Naming a Secret here keeps the credential out of values: the chart stops composing the URL into `data-plane-jwt-secret` and the pod reads yours. |
| `data-plane-api.dataPlane.components.api.redis.existingSecret.name` | `""` | Empty ⇒ the chart composes the URL from the settings above |
| `data-plane-api.dataPlane.components.api.redis.existingSecret.key` | `""` | Empty ⇒ "REDIS_URL" |
| `data-plane-api.dataPlane.components.api.redis.iamAuth` | `false` |  |
| `data-plane-api.dataPlane.components.api.redis.iamUser` | `""` |  |
| `data-plane-api.dataPlane.components.api.redis.iamCacheName` | `""` |  |
| `data-plane-api.dataPlane.components.api.redis.iamRegion` | `""` |  |
| `data-plane-api.dataPlane.components.api.redis.iamServerless` | `false` |  |
| `data-plane-api.dataPlane.components.api.redis.maxConnections` | `100` |  |
| `data-plane-api.dataPlane.components.api.redis.mgetChunkSize` | `200` |  |
| `data-plane-api.dataPlane.components.api.redis.connectTimeoutSeconds` | `""` |  |
| `data-plane-api.dataPlane.components.api.redis.socketTimeoutSeconds` | `""` |  |
| `data-plane-api.dataPlane.components.api.redis.healthCheckIntervalSeconds` | `""` |  |
| `data-plane-api.dataPlane.components.api.egress` | | TrustTest calls evaluation targets, token endpoints and LLM base URLs only at public addresses by default. To test apps on your own network, list their ranges in allowedNetworks. allowPrivateNetworks opens every RFC 1918 and ULA range, the cluster's own pod and Service IPs included, and GKE's default Service range (34.118.224.0/20). Cloud metadata, loopback, link-local, \*.svc, \*.cluster.local and single-label names stay blocked either way. Evaluation Jobs get the same settings. |
| `data-plane-api.dataPlane.components.api.egress.allowedNetworks` | `[]` | CIDRs, e.g. ["10.20.0.0/16"] |
| `data-plane-api.dataPlane.components.api.egress.allowPrivateNetworks` | `false` |  |
| `data-plane-api.dataPlane.components.api.k8sJobs.enabled` | `false` |  |
| `data-plane-api.dataPlane.components.api.k8sJobs.namespace` | `""` |  |
| `data-plane-api.dataPlane.components.api.k8sJobs.rbac.create` | `true` |  |
| `data-plane-api.dataPlane.components.api.k8sJobs.jobImage.repository` | `""` |  |
| `data-plane-api.dataPlane.components.api.k8sJobs.jobImage.tag` | `""` |  |
| `data-plane-api.dataPlane.components.api.k8sJobs.jobImage.pullPolicy` | `"IfNotPresent"` |  |
| `data-plane-api.dataPlane.components.api.k8sJobs.resources.requests.cpu` | `"100m"` |  |
| `data-plane-api.dataPlane.components.api.k8sJobs.resources.requests.memory` | `"256Mi"` |  |
| `data-plane-api.dataPlane.components.api.k8sJobs.resources.limits.cpu` | `"500m"` |  |
| `data-plane-api.dataPlane.components.api.k8sJobs.resources.limits.memory` | `"1Gi"` |  |
| `data-plane-api.dataPlane.components.api.k8sJobs.ttlSecondsAfterFinished` | `60` | Seconds a finished evaluation Job and its pod are kept. Results are already stored when a Job ends, and a large run creates one Job per test case. Raise it to read the logs of finished Jobs. |
| `data-plane-api.dataPlane.components.api.k8sJobs.backoffLimit` | `0` |  |
| `data-plane-api.dataPlane.components.api.k8sJobs.maxConcurrentJobs` | `10` |  |
| `data-plane-api.dataPlane.components.api.k8sJobs.waitTimeoutSeconds` | `1800` |  |

## `firewall`

Firewall: part of TrustGuard. In hybrid, global.products.trustguard gates workloads and TrustGuard client wiring; external always includes Firewall.

Every other key of this subchart is in [`charts/firewall/values.yaml`](../charts/firewall/values.yaml).

| Key | Default | Description |
|---|---|---|
| `firewall.securityHardening` | `true` | Adds readOnlyRootFilesystem, drops capabilities, seccomp profile. Set to false to restore prior behavior. |
| `firewall.firewall.gateway.decision` | | Gateway only. See docs/firewall-decision.md. Requires an in-cluster Firewall. |
| `firewall.firewall.gateway.decision.enabled` | `false` |  |
| `firewall.firewall.gateway.decision.doubleCheck` | `false` | Also review detector results with the decision model. |
| `firewall.firewall.gateway.decision.provider` | `"typesafe"` | neuraltrust runs in this cluster and needs workers.decision-model.enabled. The others are hosted.<br>Accepts `"neuraltrust"`, `"typesafe"`, `"liquid"`, `"cloudflare"`, `"openai"`, `"microsoft"`, `"google"`. |
| `firewall.firewall.gateway.decision.model` | `""` | Provider default, nt-decision-1 for neuraltrust. |
| `firewall.firewall.gateway.decision.url` | `""` | Full endpoint override for hosted providers only. |
| `firewall.firewall.gateway.decision.auth` | `"api_key"` | Hosted providers only. entra works with microsoft only.<br>Accepts `"api_key"`, `"entra"`. |
| `firewall.firewall.gateway.decision.apiKeyExistingSecret.name` | `""` | Required for hosted API-key auth. Leave empty for neuraltrust or Entra ID. |
| `firewall.firewall.gateway.decision.apiKeyExistingSecret.key` | `"DECISION_SERVICE_API_KEY"` |  |
| `firewall.firewall.gateway.decision.cloudflareAccountId` | `""` | Required for cloudflare unless url is supplied. |
| `firewall.firewall.gateway.decision.microsoftEntraScope` | `""` | Token scope for microsoft with auth=entra. Empty uses the Firewall default (https://cognitiveservices.azure.com/.default). |
| `firewall.firewall.gateway.decision.timeoutSeconds` | `8` |  |
| `firewall.firewall.gateway.decision.maxRetries` | `1` |  |
| `firewall.firewall.gateway.decision.retryBackoffSeconds` | `0.25` |  |
| `firewall.firewall.gateway.decision.healthCacheSeconds` | `30` |  |
| `firewall.firewall.gateway.decision.doubleCheckTimeoutSeconds` | `10` | Total time a double check may take per request; keep it below TrustGuard's firewall timeout (30 s). |
| `firewall.firewall.gateway.replicas` | `2` |  |
| `firewall.firewall.gateway.image.repository` | `"europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/firewall-cpu"` |  |
| `firewall.firewall.gateway.image.tag` | set by each release |  |
| `firewall.firewall.gateway.image.pullPolicy` | `"IfNotPresent"` |  |
| `firewall.firewall.gateway.resources.requests.cpu` | `"250m"` |  |
| `firewall.firewall.gateway.resources.requests.memory` | `"512Mi"` |  |
| `firewall.firewall.gateway.resources.limits.cpu` | `"500m"` |  |
| `firewall.firewall.gateway.resources.limits.memory` | `"1Gi"` |  |
| `firewall.firewall.gateway.startupProbe.failureThreshold` | `12` |  |
| `firewall.firewall.gateway.autoscaling.enabled` | `false` |  |
| `firewall.firewall.gateway.autoscaling.minReplicas` | `1` |  |
| `firewall.firewall.gateway.autoscaling.maxReplicas` | `4` |  |
| `firewall.firewall.gateway.autoscaling.targetCPUUtilizationPercentage` | `80` |  |
| `firewall.firewall.gateway.autoscaling.targetMemoryUtilizationPercentage` | `90` |  |
| `firewall.firewall.gateway.podDisruptionBudget.maxUnavailable` | `1` |  |
| `firewall.firewall.gateway.workerTimeoutSeconds` | `""` | Seconds the gateway waits for a worker before it answers 504 (FIREWALL_WORKER_TIMEOUT_S). Empty keeps the image default, 30 s. Raise it when CPU workers under load take longer than that to score a request. |
| `firewall.firewall.gateway.extraEnv` | `[]` | Extra env vars appended to the gateway container (list of EnvVar). |
| `firewall.firewall.gateway.extraEnvFrom` | `[]` | Extra envFrom sources appended to the gateway container (list of EnvFromSource: configMapRef/secretRef). |
| `firewall.firewall.workerDefaults` | | Default: CPU image. For GPU, override image to firewall-gpu, add nvidia.com/gpu resources, nodeSelector, tolerations, and hostIPC (see values-dataplane-gpu.yaml.example). |
| `firewall.firewall.workerDefaults.deploymentStrategy` | `"Recreate"` | Recreate terminates the old pod before starting the new one. Prefer this over RollingUpdate for ML workers (heavy CPU/RAM): maxSurge: 1 doubles capacity during rollouts and leaves the new pod Pending on small clusters. |
| `firewall.firewall.workerDefaults.image.repository` | `"europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/firewall-cpu"` |  |
| `firewall.firewall.workerDefaults.image.tag` | set by each release | Keep in lockstep with gateway.image.tag. |
| `firewall.firewall.workerDefaults.image.pullPolicy` | `"IfNotPresent"` |  |
| `firewall.firewall.workerDefaults.replicas` | `1` |  |
| `firewall.firewall.workerDefaults.resources` | | CPU-worker default: one HF transformer (~86M-class) per pod via ONNX. 3Gi/4Gi gives ONNX runtime headroom under concurrent requests. The heavier topic-guard worker overrides this below. |
| `firewall.firewall.workerDefaults.resources.requests.cpu` | `"1000m"` |  |
| `firewall.firewall.workerDefaults.resources.requests.memory` | `"3Gi"` |  |
| `firewall.firewall.workerDefaults.resources.limits.cpu` | `"2000m"` |  |
| `firewall.firewall.workerDefaults.resources.limits.memory` | `"4Gi"` |  |
| `firewall.firewall.workerDefaults.nodeSelector` | `{}` |  |
| `firewall.firewall.workerDefaults.tolerations` | `[]` |  |
| `firewall.firewall.workerDefaults.hostIPC` | `false` |  |
| `firewall.firewall.workerDefaults.startupProbe.failureThreshold` | `36` |  |
| `firewall.firewall.workerDefaults.autoscaling.enabled` | `false` |  |
| `firewall.firewall.workerDefaults.autoscaling.minReplicas` | `1` |  |
| `firewall.firewall.workerDefaults.autoscaling.maxReplicas` | `2` | Scales on CPU only: a model's memory use is constant per pod. |
| `firewall.firewall.workerDefaults.autoscaling.targetCPUUtilizationPercentage` | `80` |  |
| `firewall.firewall.workerDefaults.podDisruptionBudget.maxUnavailable` | `1` |  |
| `firewall.firewall.workers` | | Per-worker extraEnv / extraEnvFrom default to empty; add them under a worker entry to inject extra env vars or envFrom sources into that specific worker container. Example:<br>toxicity:<br>enabled: true<br>module: src.workers.toxicity.app:app<br>extraEnv:<br>- name: MY_VAR<br>value: "literal"<br>extraEnvFrom:<br>- configMapRef: { name: my-configmap } |
| `firewall.firewall.workers.decision-model` | | Optional dedicated GPU. Deploy before or alongside gateway.decision.provider=neuraltrust. |
| `firewall.firewall.workers.decision-model.enabled` | `false` |  |
| `firewall.firewall.workers.decision-model.module` | `"src.workers.decision_model.app:app"` |  |
| `firewall.firewall.workers.decision-model.image.repository` | `"europe-west1-docker.pkg.dev/neuraltrust-app-prod/nt-docker/firewall-decision-model"` |  |
| `firewall.firewall.workers.toxicity.enabled` | `true` |  |
| `firewall.firewall.workers.toxicity.module` | `"src.workers.toxicity.app:app"` |  |
| `firewall.firewall.workers.toxicity.extraEnv` | `[]` |  |
| `firewall.firewall.workers.toxicity.extraEnvFrom` | `[]` |  |
| `firewall.firewall.workers.indirect-prompt-injections` | | Gateway /v1/toolguard forwards here (deprecated path). |
| `firewall.firewall.workers.indirect-prompt-injections.enabled` | `true` |  |
| `firewall.firewall.workers.indirect-prompt-injections.module` | `"src.workers.indirect_prompt_injections.app:app"` |  |
| `firewall.firewall.workers.indirect-prompt-injections.extraEnv` | `[]` |  |
| `firewall.firewall.workers.indirect-prompt-injections.extraEnvFrom` | `[]` |  |
| `firewall.firewall.workers.prompt-jailbreak.enabled` | `true` |  |
| `firewall.firewall.workers.prompt-jailbreak.module` | `"src.workers.prompt_jailbreak.app:app"` |  |
| `firewall.firewall.workers.prompt-jailbreak.extraEnv` | `[]` |  |
| `firewall.firewall.workers.prompt-jailbreak.extraEnvFrom` | `[]` |  |
| `firewall.firewall.workers.shell-risk` | | Optional. Scores how risky a shell command is, at the gateway's /v1/shell-risk. TrustGuard does not call it, so no guard needs it. |
| `firewall.firewall.workers.shell-risk.enabled` | `false` |  |
| `firewall.firewall.workers.shell-risk.module` | `"src.workers.shell_risk.app:app"` |  |
| `firewall.firewall.workers.shell-risk.extraEnv` | `[]` |  |
| `firewall.firewall.workers.shell-risk.extraEnvFrom` | `[]` |  |
| `firewall.firewall.redis` | | Recommended Redis cache for model scores; see charts/firewall/values.yaml. |
| `firewall.firewall.redis.enabled` | `true` |  |
| `firewall.firewall.redis.db` | `"0"` | Keys are prefixed "fw:", so sharing db 0 with the other services is safe. |
| `firewall.firewall.redis.login` | `""` | Empty: a password, or GCP IAM through global.redis.authMode.<br>Accepts `"aws"`, `"azure"`. |
| `firewall.firewall.redis.iamUser` | `""` | aws: the ElastiCache IAM user ID (REDIS_USERNAME) |
| `firewall.firewall.redis.iamCacheName` | `""` | aws: the replication group ID (REDIS_CACHE_NAME) |
| `firewall.firewall.redis.iamRegion` | `""` | aws: AWS_REGION; IRSA usually sets it |
| `firewall.firewall.config.pythonUnbuffered` | `"1"` |  |
| `firewall.firewall.config.pythonDontWriteBytecode` | `"1"` |  |
| `firewall.firewall.config.pythonPath` | `"/app"` |  |
| `firewall.firewall.config.hfHome` | `"/root/.cache/huggingface"` | Both must sit under a writable mount (read-only root with securityHardening). Workers write $HF_HOME/modules at startup: transformers copies the tokenizer code the jailbreak and IPI checkpoints ship there. |
| `firewall.firewall.config.otelEnabled` | `""` | "" follows the resolved endpoint: on external/saas the in-release ClickStack collector resolves, so the SDK comes up; in hybrid nothing resolves and it stays off. Set "true"/"false" to decide explicitly.<br>Accepts `"true"`, `"false"`. |
| `firewall.firewall.secrets.jwtSecret` | `""` |  |
| `firewall.firewall.serviceAccount.create` | `true` |  |
| `firewall.firewall.serviceAccount.name` | `"firewall"` |  |
| `firewall.firewall.serviceAccount.annotations` | `{}` |  |
| `firewall.firewall.podSecurityContext.fsGroup` | `2000` |  |
| `firewall.firewall.securityContext.capabilities.drop` | `["ALL"]` |  |
| `firewall.firewall.securityContext.readOnlyRootFilesystem` | `false` |  |
| `firewall.firewall.securityContext.allowPrivilegeEscalation` | `false` |  |
| `firewall.firewall.securityContext.runAsNonRoot` | `false` |  |
| `firewall.firewall.securityContext.runAsUser` | `0` |  |
| `firewall.firewall.healthCheckPolicy.enabled` | `false` |  |

## `watchdog`

Watchdog (optional): self-monitoring + self-healing.

Every other key of this subchart is in [`charts/watchdog/values.yaml`](../charts/watchdog/values.yaml).

| Key | Default | Description |
|---|---|---|
| `watchdog.enabled` | `false` |  |
| `watchdog.configMap` | | The umbrella renders this ConfigMap with full product/DataAgent context so topology checks use the exact same instance gates as the workloads. |
| `watchdog.configMap.create` | `false` |  |
| `watchdog.configMap.umbrellaTopologyChecks` | `true` |  |
