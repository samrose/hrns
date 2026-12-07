# Development environment

This project uses a Nix flake (a pinned, reproducible definition of tools) for
`aarch64-darwin` (macOS on Apple silicon). One command gives you:

1. **Kandev**: a task board that runs coding agents in git worktrees.
2. **Structurizr**: the C4 architecture model in `docs/architecture/workspace.dsl`, with diagrams in the browser.
3. **CI observability**: traces, metrics and failure log text of GitHub Actions, in a local Grafana.
4. **A shell** with all of this, Claude Code, and the language toolchain of the project.

The environment supplies the language toolchain. It does not supply library
dependencies. Your normal tools (`go mod`, `mix deps.get`, `cargo`, `npm`, `uv`) do that.

## First setup

```sh
git add -A                 # Nix reads only git-tracked files (see below)
nix develop                # or: direnv allow
cp .env.example .env       # then fill in the values (optional)
hrns up                   # start all services
hrns wait                 # wait until each service is ready
hrns urls                 # show the addresses
```

Daily start: `nix develop`, then `hrns up`. Daily stop: `hrns down`.

## IMPORTANT: Nix reads only git-tracked files

A flake in a git repository sees only the files that git tracks. A new
`.tool-versions` or `go.mod` has no effect until you run `git add` for it.
A commit is not necessary. If the shell banner says "No toolchain was
detected", this is the usual cause.

## How the language toolchain is selected

The files in `nix/toolchains/` read your version files at evaluation time:

| Ecosystem | Files (first has priority) |
|---|---|
| Go | `go.mod` (`toolchain` line, then `go` line), `.tool-versions` |
| Elixir and Erlang | `.tool-versions`, `mix.exs` (`elixir:` requirement) |
| Rust | `rust-toolchain.toml`, `rust-toolchain`, `.tool-versions`, `Cargo.toml` (`rust-version`) |
| Node.js | `.nvmrc`, `.node-version`, `.tool-versions`, `package.json` (`engines.node`) |
| Python | `.python-version`, `.tool-versions`, `pyproject.toml` (`requires-python`) |
| Other tools | `.tool-versions` (for example java, ruby, zig, deno, bun) |

Nobody edits the flake when a version changes. If the pinned nixpkgs does not
have the version, evaluation stops with a message that names the file, the
required version, the available versions and the correction
(usually `nix flake update nixpkgs`). Go runs with `GOTOOLCHAIN=local`, so Go
never downloads a different toolchain.

### Add an ecosystem

1. Add one file `nix/toolchains/<name>.nix`. Use `nix/toolchains/python.nix` as the pattern.
   The file is a function that returns `claims` (its `.tool-versions` names), `packages` and `tools`.
2. No list needs a change. `nix/toolchains/default.nix` imports every file in the directory.
3. Run `git add nix/toolchains/<name>.nix`, then `nix develop`.

For a tool that needs only a `.tool-versions` line, add one entry to the
`known` table in `nix/toolchains/tool-versions.nix`.

## Work on code in a different directory

The environment can be in one directory and the code in other directories.
Add each code directory to the list of projects one time:

```sh
hrns add /path/to/code            # the name is the directory name ("code")
hrns add /path/to/other api       # or give a name
hrns projects                     # show the list
hrns remove api                   # remove from the list (the directory stays)
```

Then use the name (a path works too):

```sh
hrns shell code                   # open a shell in that directory with its toolchain
hrns shell code go test ./...     # or run one command there
```

The list is the file `.hrns-projects` in the directory of the environment. It
holds paths of this machine, so it is git-ignored. `hrns up` watches the
GitHub repository (the `origin` remote) of each project in the list.

- The toolchain detectors read the version files of `/path/to/code`, not of this directory.
- Nix copies the git-tracked files of that repository to the Nix store and reads them there.
  Evaluation stays pure. Run `git add` for a new version file first.
- After a change to a version file, leave the shell and run `hrns shell` again.
- If the path is a subdirectory of a git repository, the detectors read the repository root.
- If the path is not in a git repository, Nix copies the full directory. That can be slow.
- State, `.env` and the services stay in the directory of the environment.
- In that shell, `hrns up` watches the GitHub repository of the code directory (its `origin` remote).
  It shows the architecture model of the code directory if `docs/architecture/workspace.dsl` exists there.
- Outside of that shell, `hrns --project <name or path> up` does the same for the services.

Without `hrns`, the equal command is:

```sh
nix develop /path/to/environment --override-input project git+file:///path/to/code
```

## Services

`hrns up` starts nine services with process-compose (a process supervisor).
All state is in `.devstate/` (git-ignored). Every service listens on
`127.0.0.1` only. Ports are in `nix/settings.nix`.

| Service | Address |
|---|---|
| Kandev | http://127.0.0.1:38429 |
| Structurizr | http://127.0.0.1:8200 |
| Structurizr MCP server | http://127.0.0.1:8201/mcp (local, used by `.mcp.json`) |
| Grafana | http://127.0.0.1:3000 (folder "CI", no login) |
| Prometheus / Loki / Tempo | :9090 / :3100 / :3200 |

Commands: `hrns add | remove | projects | shell | up | down | status | wait | logs <service> | restart <service> | urls | env`.

## CI observability: two operating modes

### Mode 1: without a public address (polling only)

Set `GITHUB_TOKEN` in `.env`. Nothing else is necessary.

- The CI log collector polls the GitHub API each 60 seconds. It stores the log
  text of failed runs in Loki and counts them in the metric `cicd.pipeline.run.errors`.
- The Collector scrapes pull request and branch metrics.
- You get: the "CI failures" and "CI version control" dashboards, and the log panels.
- You do not get: traces. Panels that need traces say "No trace data".

### Mode 2: with a public address (webhooks)

GitHub sends webhooks only to a public HTTPS address. This template does not
make a tunnel. You supply a public address that forwards to
`http://127.0.0.1:19418`. Then configure the webhook in GitHub
(repository, Settings, Webhooks, Add webhook):

| Field | Value |
|---|---|
| Payload URL | `https://<your public address>/events` |
| Content type | `application/json` |
| Secret | the value of `GITHUB_WEBHOOK_SECRET` in `.env` |
| SSL verification | enabled |
| Events | "Let me select individual events": **Workflow jobs** and **Workflow runs** only |

You then get traces (one for each run: workflow, jobs, queue time, steps) and
all dashboards. Logs still come by polling. Optional: a second webhook to
`http://127.0.0.1:9469/webhook` (same secret, event **Workflow runs**) makes
log collection start immediately.

If `GITHUB_WEBHOOK_SECRET` is empty, the endpoints accept unsigned requests.
Always set it when you use a public address.

### WARNING: job logs can contain secrets

GitHub masks registered secrets in logs, but a job can print a secret that
GitHub does not know. The log text is stored unencrypted in `.devstate/loki/`.
Keep the services on `localhost`, and do not share `.devstate/`.

### Data volume and retention

All values are in `nix/settings.nix`. After a change, enter the shell again
and run `hrns down` and `hrns up`.

- `logs.conclusions`: `"failed"` (default) or `"all"`.
- `logs.retention`: default `168h`. `logs.maxRunBytes`: default 20 MB for each run.
- `metricsRetention` (30d), `tracesRetention` (168h).

### Test without GitHub

`python3 tests/replay.py` exists in the template source repository, not in
your project. It replays recorded webhooks and logs into the services.

## Secrets

Secrets never go in the repository. `.env` is git-ignored. `.env.example`
lists every variable.

## Containers

The shell has the `docker` client and `colima` (a container runtime for
macOS). Nothing starts a runtime automatically. Start it when you need it:

```sh
colima start
```

## Architecture model

- Edit `docs/architecture/workspace.dsl`. View it at http://127.0.0.1:8200.
- Check it: `structurizr validate -workspace docs/architecture/workspace.dsl`
  and `structurizr inspect -workspace docs/architecture/workspace.dsl -severity error`.
- `nix flake check` and `.github/workflows/architecture.yml` run the same checks.
- A manual diagram layout is stored in `.devstate/` and is not committed. The starter uses automatic layout.

## Update a pinned tool

- nixpkgs tools (Grafana data stores, Collector, Claude Code, language versions): `nix flake update nixpkgs`, then review `git diff flake.lock`.
- Kandev, Structurizr, Structurizr MCP, Grafana: edit `version` and `hash` in `nix/pkgs/<tool>.nix`.
  Get the hash with `nix store prefetch-file --hash-type sha256 <address>`.
  For `structurizr-mcp.nix`, set `mvnHash = "";`, build, and copy the hash that Nix prints.

## Known limits

- Kandev checks GitHub for a new release at start and each 6 hours. It does not install anything. No switch to disable this was found.
- Some agent definitions in Kandev start an agent through `npx -y`, which downloads at run time. Use the Claude Code agent from this shell to stay inside the pinned set.
- Claude Code asks one time for approval of the project MCP server in `.mcp.json`.
- The step of a log line is found by time. A line in the same second as a step change can show the adjacent step.
- Only `aarch64-darwin` is tested.
