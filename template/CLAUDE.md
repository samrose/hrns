# Rules for agents in this repository

This repository uses a Nix development environment (see `README-devenv.md`).
The environment supplies the language toolchain and the tools below. It does
not supply the project's library dependencies.

## 1. Keep the architecture model current

The architecture model is `docs/architecture/workspace.dsl` (Structurizr DSL,
a text language for C4 architecture models).

If a change adds, removes or renames a system, a container or a component,
or changes a dependency between them, do these steps in the same change:

1. Update `docs/architecture/workspace.dsl`.
2. Run `structurizr validate -workspace docs/architecture/workspace.dsl`.
3. Run `structurizr inspect -workspace docs/architecture/workspace.dsl -severity error`.
4. Correct the model until the two commands exit with 0.

The Structurizr MCP server (`.mcp.json`, name `structurizr`) can parse and
inspect DSL text too. It runs locally. Start it with `stack up`.

## 2. Use the dependency tool of the ecosystem to find real dependencies

Do not guess the dependencies between components. Read them from the code:

| Ecosystem | Command |
|---|---|
| Go | `go list -deps ./...`, `go mod graph`, and `go-arch-lint check` if `.go-arch-lint.yml` exists |
| Elixir | `mix xref graph`, `mix deps.tree` |
| Rust | `cargo tree`, `cargo metadata --format-version 1` |
| Node.js | `npm ls --all` (or the equal command of the project's package manager) |
| Python | `python -m pip list`, or `uv tree` / `poetry show --tree` if the project uses that tool |

## 3. Model only three levels

Use only the Context, Container and Component levels of the C4 model. Do not
add a Code level (classes, functions).

## 4. Mapping

Keep this section current. It says which code location is which model element.

| Model element (identifier in `workspace.dsl`) | Level | Code location |
|---|---|---|
| REPLACE: `system` | Software system | REPLACE: the repository |
| REPLACE: `system.app` | Container | REPLACE: for example `cmd/app/` |

## 5. If you change a version file, check the shell

Version files are the files that the toolchain detectors read: `go.mod`,
`.tool-versions`, `mix.exs`, `rust-toolchain.toml`, `Cargo.toml`, `.nvmrc`,
`.node-version`, `package.json`, `.python-version`, `pyproject.toml`.

After a change to one of them:

1. Run `git add` for the file (Nix reads only git-tracked files).
2. Run `nix develop --command true`.
3. If evaluation fails because the pinned nixpkgs does not have the version,
   do not edit `nix/`. Run `nix flake update nixpkgs` (for Rust:
   `nix flake update rust-overlay`), then show the `git diff flake.lock`
   output to the human and wait for approval before you commit it.

## 6. Pinned tools need human approval

Do not change a version, an address or a hash in `nix/pkgs/`, the inputs in
`flake.nix`, or `flake.lock` without approval from the human. Propose the
change and show the diff.

## 7. After a CI failure, read the local logs first

The log text of failed CI jobs is in the local Loki (the log store), if the
services are up and `GITHUB_TOKEN` is set in `.env`.

- Loki address: `http://127.0.0.1:3100` (`stack env` prints `STACK_LOKI_URL`).
- Grafana dashboard "CI failures": `http://127.0.0.1:3000/d/ci-failures`.
- Query for the failed steps of one run (LogQL, the Loki query language):

  ```
  {service_name="github-actions", github_conclusion!="success"} | github_run_id="<RUN_ID>" | github_step_conclusion="failure"
  ```

- The same query with `curl`:

  ```sh
  curl -sG "$STACK_LOKI_URL/loki/api/v1/query_range" \
    --data-urlencode 'query={service_name="github-actions", github_conclusion!="success"} | github_run_id="<RUN_ID>" | github_step_conclusion="failure"' \
    --data-urlencode "start=$(( $(date +%s) - 86400 ))000000000" \
    --data-urlencode 'limit=2000' --data-urlencode 'direction=forward' \
    | jq -r '.data.result[].values[][1]'
  ```

- Filter by branch with `| github_branch="<BRANCH>"` in place of the run ID.

If Loki has no lines for the run, say so, and then use `gh run view <RUN_ID> --log-failed`.
Log text can contain secrets. Do not copy it into commits, issues or pull requests.
