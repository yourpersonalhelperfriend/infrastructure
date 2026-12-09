# infrastructure

The NixOS systems, built the same way as nexus: one flake in [`systems/`](systems/README.md) with
the shared modules in `systems/lib/` and one host, **gideon**, in `systems/impl/gideon/`. Pushes to
`main` that change `systems/` are deployed by [`.github/workflows/deploy.yml`](.github/workflows/deploy.yml)
through Cloudflare Tunnels ([`systems/infra/`](systems/infra/README.md)).

No secrets are in this repo. Before the first install, fill in the TODOs (`grep -rn TODO .`) and
make the sops files as [`systems/secrets/README.md`](systems/secrets/README.md) says.
