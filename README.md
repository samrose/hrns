# hrns: a Nix flake template for supervised multi-agent development

Target: `aarch64-darwin` (macOS on Apple silicon).

Use it in a project:

```sh
cd your-project
nix flake init -t github:<owner>/hrns     # or: -t /path/to/hrns
git add -A
nix develop
```

`nix flake init` does not overwrite a file that exists (for example
`.gitignore`). It reports the conflict. Merge those files manually.

What you get, and how to use it: [`template/README-devenv.md`](template/README-devenv.md).

## Layout

| Path | Content |
|---|---|
| `flake.nix` | Exposes `templates.default`. Uses the template on this repository itself. |
| `template/` | The files that `nix flake init -t` copies. |
| `template/nix/toolchains/` | One detector for each ecosystem. |
| `template/nix/pkgs/` | Pinned packages that nixpkgs does not have: Kandev, Structurizr, Structurizr MCP, Grafana, the CI log collector. |
| `template/nix/services/` | The service definitions and the `stack` command. |
| `template/observability/` | Collector, Prometheus, Tempo, Loki and Grafana configuration, and dashboards. |
| `tests/fixtures/toolchains/` | One fake project for each ecosystem and each error case. |
| `tests/fixtures/ci/` | Recorded-format webhook payloads and job logs (synthetic data). |
| `tests/replay.py` | Replays the CI fixtures into the running services. |
| `tools/gen-dashboards.py` | Writes the four dashboard files. |
| `DECISIONS.md` | Each decision, its reason and the alternative. |

## Tests

```sh
nix flake check                              # detectors, configs, model, log collector unit tests
nix develop .#fixture-go -c go version       # one shell for each fixture
nix develop -c sh -c 'stack up && stack wait && python3 tests/replay.py'
```

After a `nix flake update`, run `cp flake.lock template/flake.lock`. A check fails if the two files differ.

## License

Apache License 2.0. See [`LICENSE`](LICENSE). The license covers the files of this repository. The tools that the flake fetches (for example Kandev, Grafana, Structurizr) keep their own licenses.
