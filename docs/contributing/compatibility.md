# Compatibility

An operator's existing `values.yaml` must keep installing and upgrading.

Helm ignores unknown keys, so removing a key from `values.yaml` is usually safe.
The hazards are a template that still reads the key, a `required` or `fail`
call, a value the deployed binary parses, and an assertion in
`values.schema.json`: Helm refuses the upgrade of a release whose values break
it. The schema may refuse only what the templates already refuse in every
deployment mode, which render scenario 68 checks.

## Rules

1. **Every new value has a default.** The only exceptions are fail-closed
   requirements that `templates/validate-values.yaml` checks and
   `values-required.yaml` documents.
2. **Optional add-ons sit behind a flag** with a safe off state.
3. **Never rename default resources.** External tooling (scrapes, network
   policies, service meshes, backups) depends on names such as
   `control-plane-api`, `control-plane-app`, `data-plane-api`,
   `control-plane-postgresql`, `postgresql-secrets`, `redis`, `redis-secrets`
   and `neuraltrust-watchdog`, and on Service and PVC names. A structural move
   keeps `metadata.name`, selectors and PVCs identical.
4. **Never rename a Secret or a Secret key** on a live install without emitting
   both names during a migration window.
5. **Keep `lookup`-based secret reuse** (`resolveSecret`), so an upgrade never
   rotates a credential.
6. **Prefer additive template changes.**

## Scope

This chart line is v2 only. The v1 gateway and Kafka are maintained on the
`v1.14.x` release line; v1 users install with `--version ~1.14.0`. Do not
reintroduce v1 components, `neuraltrust-*` value roots or a platform-version
switch here.
