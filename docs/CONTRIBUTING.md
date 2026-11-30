# Contributing

This chart installs on clusters we do not control, and operators upgrade at their
own pace. Every change has to keep an existing `values.yaml` installing.

## Before you open a pull request

```bash
bash scripts/test-helm-render.sh   # render assertions in scripts/helm-render-tests/
ruby scripts/render-diff.rb main   # diff of the documented install shapes against main
```

`render-diff` runs in CI too. A change to the rendered output needs the
`render-diff-approved` label, and a breaking change (a Secret, PVC or
StatefulSet removed, a Secret key dropped) needs `breaking-change`.

Running the render suite can refresh `Chart.lock`. Restore it with
`git checkout -- Chart.lock` unless you meant to change a dependency.

## Releases

A merge to `main` that touches chart files cuts a new chart release. Markdown,
`docs/**`, `*.yaml.example`, `scripts/**` and `.github/**` do not. Subchart
templates are packaged from their source directories, so editing one needs no
subchart version bump.

## Keep private data out

This repository is public. Never commit:

- customer or environment names, domains, hostnames, IPs or registry hosts
- cloud project, account, subscription or cluster identifiers
- credentials, or values shaped like one
- names of people

Use placeholders: `example.com`, `registry.example.com`, `<client>`, `<region>`,
and RFC 5737 addresses such as `192.0.2.10`. `accounts/`, `regions/`, `local/`
and `my-values*.yaml` are gitignored because they hold real environments; do
not cite their file names or copy values out of them. Turn a useful overlay into
a generic `values-*.yaml.example` instead.

## Conventions

| Working on | Read |
|---|---|
| any change | [compatibility](contributing/compatibility.md), [values](contributing/values.md) |
| `templates/**`, `charts/*/templates/**` | [templates](contributing/templates.md) |
| Secrets, `_helpers.tpl`, `create-secrets.sh` | [secrets](contributing/secrets.md) |
| a new or changed deployable component, observability, the watchdog | [components](contributing/components.md) |
| deployment modes and topology | [topology](contributing/topology.md) |
