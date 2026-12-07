# Decisions

Each entry gives the decision, the reason, and the alternative that was not selected.

## Toolchain detectors

### D1. Rust versions come from `rust-overlay`, not `fenix`

- **Decision:** The flake has the input `oxalica/rust-overlay`. The Rust detector reads `pkgs.rust-bin`.
- **Reason:** nixpkgs has only one Rust version. `rust-overlay` holds a manifest (a list of files with
  their hashes) for every stable release, so `flake.lock` pins all hashes. A project needs no hash
  of its own. Tested: `rust-bin.stable."1.84.1".default` evaluates in pure mode.
- **Alternative:** `nix-community/fenix`. For an exact old version, `fenix` needs a `sha256` value
  for each toolchain. That is a second place to edit when the project changes its Rust version,
  which the central rule does not permit.
- **Result:** For Rust, the correction in an error message is `nix flake update rust-overlay`, not
  `nix flake update nixpkgs`.

### D2. "Required version" means "this package line, and not older"

- **Decision:** nixpkgs has one package for each version line (Go 1.26, Python 3.12, Node.js 22).
  The detector selects the line that the file names. It fails if the nixpkgs version is older than
  the required version. It accepts a newer patch version (file: `1.26.3`, nixpkgs: `1.26.11`).
- **Reason:** nixpkgs does not keep old patch versions. An exact patch match is possible only if
  the project pins an old nixpkgs. A newer patch of the same line is compatible by the rules of
  each of these languages.
- **Exception:** Rust. `rust-overlay` has every patch version, so `1.84.1` selects exactly `1.84.1`.
- **Alternative:** Fail unless the patch version is equal. That makes the shell fail after almost
  every `nix flake update`.

### D3. A range selects the oldest version that satisfies it

- **Decision:** If the only source is a range (`requires-python = ">=3.11"`, `elixir: "~> 1.19"`,
  `rust-version = "1.82"`, `engines.node`), the detector selects the oldest available version in
  the range.
- **Reason:** The result is stable (a nixpkgs update does not move the project to a new language
  version without a file change), and it tests the minimum that the project promises.
- **Alternative:** The newest version in the range. That changes the toolchain on a nixpkgs update.

### D4. A pin and a range that disagree are a conflict

- **Decision:** A pin (`.nvmrc`, `.python-version`, `.tool-versions`, `rust-toolchain.toml`) is the
  requirement. If a range in a second file does not accept the selected version, evaluation fails
  and names both files. Two pins conflict if they differ in a component that both have
  (`22` and `22.11.0` agree. `22` and `24.1.0` conflict).
- **Go:** If `go.mod` has a `toolchain` line, that line is the pin and the `go` line is the minimum.
  `go 1.26` with `toolchain go1.27.0` is valid Go and is not a conflict.

### D5. A tool in `.tool-versions` that nixpkgs does not have is reported, not an error

- **Decision:** The generic detector prints "not managed" for such a tool in the shell banner.
- **Reason:** The requirement limits the generic detector to tools "that nixpkgs has". A failure
  would stop the shell for a tool that Nix cannot supply.
- **Alternative:** Fail. Not selected for the reason above. A known tool with a version that
  nixpkgs does not have does fail.

### D6. Detectors are found by directory listing

- **Decision:** `nix/toolchains/default.nix` imports every `.nix` file in its directory. Each
  detector states the `.tool-versions` names that it owns (`claims`).
- **Reason:** A new ecosystem needs one new file and one new fixture, and no change to a list.

### D7. `go-arch-lint` is active only if `.go-arch-lint.yml` is git-tracked

- **Decision:** The Go detector adds `go-arch-lint` to the shell when the project has its
  configuration file. It builds the tool from source with the selected Go.
- **Reason:** The tool is optional, and the file shows that the project uses it.
- **Cost:** One source build (about one minute) for each Go version, because the binary cache has
  only the build with the default Go.

## Pinned packages

### D8. Kandev: the prebuilt "standard" archive

- **Decision:** `kandev-macos-arm64.tar.gz` from release v0.107.0, unchanged (no strip, no fixup),
  with a wrapper that sets `KANDEV_BUNDLE_DIR`.
- **Reason:** The archive contains `kandev` and the host `agentctl` (the helper process that owns
  the agent subprocess). A local run needs nothing more. The separate `agentctl-darwin-arm64.gz`
  asset is a helper for remote executors and is not necessary. The executables have a valid ad hoc
  signature from the Go linker, and an unchanged file keeps it.
- **Alternative:** The "full" archive (169 MB). It adds helpers for Docker, SSH and Kubernetes
  executors. Not selected, because the template does not start a container runtime. With the
  standard archive, Kandev downloads such a helper the first time a remote executor needs it.

### D9. Structurizr: prebuilt `.war`, marked unfree

- **Decision:** `https://download.structurizr.com/structurizr-2026.10.26.war` with Temurin Java 21.
  The package license is Apache-2.0 plus unfree, and `structurizr` is in the `unfree` list.
- **Reason:** The prebuilt file contains a closed part (the `server` command and an EULA) that is
  not in the Apache-2.0 repository. The commands that the template uses are free of charge.
- **Alternative:** A source build with Maven (Apache-2.0 only). Not selected: a long build for the
  same commands.
- **Note:** GitHub releases of Structurizr have no assets. The documentation page with download
  links still shows version 2026.09.19. The address above follows the same pattern, downloads, and
  its manifest says `Implementation-Version: 2026.10.26`. The publisher gives no checksum file.

### D10. Structurizr state goes in the state directory through symbolic links

- **Decision:** `structurizr local` always writes `workspace.json` and `.structurizr/` into its data
  directory. The service gives it `.devstate/structurizr/`, which holds symbolic links to each
  entry of `docs/architecture/`.
- **Reason:** All service state must be in one git-ignored directory, and `docs/architecture/`
  must stay clean. Tested: the viewer reads the linked `workspace.dsl` and writes only in the
  state directory.
- **Result:** A manual diagram layout is stored in `workspace.json` in the state directory, so it
  is not committed. The starter uses `autolayout` in every view. A new file in
  `docs/architecture/` is linked at the next `hrns up`.
- **Alternative:** Point Structurizr at `docs/architecture/` and git-ignore its files there.

### D11. `structurizr inspect` runs with `-severity error`

- **Decision:** All documented commands use `structurizr inspect ... -severity error`.
- **Reason:** In version 2026.10.26, `inspect` exits with 1 if it prints any line, also for the
  `info` and `ignore` levels. Without the option, a correct model fails the check.

### D12. Grafana: the official archive, not the nixpkgs package

- **Decision:** `nix/pkgs/grafana.nix` fetches `grafana_13.3.2_..._darwin_arm64.tar.gz` from
  `dl.grafana.com`. The hash is equal to the sha256 that Grafana publishes.
- **Reason:** The nixpkgs package 13.3.2 is not in the binary cache for aarch64-darwin (a local
  build needs 2.8 GiB of inputs). The nixpkgs package also has no Prometheus, Loki or Tempo data
  source plugin. The official archive has them bundled, and its ad hoc signature is intact.
- **Alternative:** nixpkgs `grafana` plus `grafanaPlugins.*`. Not selected because of the build time.

### D13. Structurizr MCP server: source build with Maven

- **Decision:** `buildMavenPackage` of the `structurizr-mcp` module at tag 2026.10.26.
- **Reason:** The publisher has no binary release of the MCP server. The hosted instance is not permitted.
- **Cost:** First build: about 5 minutes and 237 MiB of Maven dependencies (pinned by `mvnHash`).

## CI observability

### D14. Own log collector, because the GitHub receiver has no logs

- **Decision:** `nix/pkgs/ci-log-collector` (Go, standard library only) polls the GitHub API,
  downloads job logs and sends them as OTLP logs through the Collector to Loki.
- **Reason:** The GitHub receiver 0.166.0 registers only metrics and traces (source: `factory.go`).
- **Detail:** It computes the same trace ID and span IDs as the receiver, so logs and traces join.
  A unit test compares the IDs with values from a run of the real receiver. A state file for each
  repository prevents a second send after a restart.
- **Limit:** The API gives one log file for each job. The collector assigns a line to a step by
  time, so a line in the second of a step change can get the adjacent step.
- **Limit:** A poll sees a run by its completion time in the `lookback` period. A re-run of a much
  older run is found only if the API lists it in that period.

### D15. `cicd.pipeline.run.errors` comes from the log collector

- **Decision:** The log collector emits this counter (attributes `cicd.pipeline.name`, `error.type`).
- **Reason:** The receiver emits no `cicd.*` metric. The collector sees every failed run by polling,
  so the counter works without webhooks. It sends the value each minute so that Prometheus keeps the series.

### D16. One set of `github.*` attributes on traces and logs

- **Decision:** A `transform` processor in the Collector reads the webhook payload (span event) and
  sets `github.repository`, `github.workflow`, `github.branch`, `github.job`, `github.run_id` and
  related attributes. The log collector sets the same names.
- **Reason:** In the receiver, `cicd.pipeline.name` is the workflow name on a run span but the job
  name on a job span, and a job has no run ID or workflow name. Dashboard variables need one
  meaning for each name. `github.repository` is `owner/name`.
- **Alternative:** Use the receiver's attributes directly. Not selected for the reason above.

### D17. Metrics go to Prometheus by OTLP

- **Decision:** The Collector sends metrics to Prometheus's OTLP endpoint, with a short list of
  promoted resource attributes.
- **Reason:** `github.repository` must be a label on the scraper's `vcs.*` metrics.
- **Alternative:** The Collector `prometheus` exporter with a scrape (the research recommendation,
  because it makes no `target_info` series). Not selected because it gives no resource labels.
  The Collector groups span metrics by `service.name`, so `target_info` stays small (3 series in the test).

### D18. Dashboards use "value now minus value one period ago", not `increase()`

- **Decision:** See `inc()` in `tools/gen-dashboards.py`.
- **Reason:** A CI series often starts at 1 (a new branch). PromQL `increase()` gives 0 for it.
- **Result:** Span metrics count a run at its arrival time. The counters start at 0 when the
  Collector restarts, and the expression then shows 0 for that period, not a negative value.

### D19. Settings that this machine made necessary

- Loki `ingester.wal.disk_full_threshold: 0`: Loki refuses all writes when the disk is more than
  90% full. A developer laptop is often in that state.
- Loki time sharding and Tempo `ingestion_time_range_slack: 720h`: CI data arrives with past timestamps.
- Port 8080 (the default of three of the tools) is not used. All ports are in `nix/settings.nix`.

### D20. Service state is in `.devstate/` of each checkout

- **Decision:** One state directory for each checkout, and fixed ports.
- **Result:** Only one checkout can run the services at a time. Kandev worktrees are below `.devstate/kandev`.
- **Alternative:** A per-user directory. Not selected: the requirement is a git-ignored directory in the project.

### D21. The reference project gave ideas only

- **Decision:** Nothing from `vipulgupta2048/github-actions-observability` is copied or adapted.
- **Reason:** Its license text is not a standard license (GitHub reports no SPDX identifier), and
  its dashboards have defects. The idea "derive a counter and a histogram from spans" is general practice.

### D22. Kandev run-time network behavior is documented, not patched

- **Decision:** The Kandev binary is unchanged. `README-devenv.md` states that Kandev checks for a new release
  (no install), and that some agent definitions use `npx -y`.
- **Reason:** No configuration switch was found, and a change to the binary is outside the scope.

### D23. Code in a different directory: a `project` flake input

- **Decision:** The flake has a non-flake input `project`. `hrns shell <path>` runs
  `nix develop <environment> --override-input project git+file://<path>`. If the input directory is
  not empty, the detectors read it in place of the flake's own directory.
- **Reason:** Pure evaluation cannot read an environment variable or an arbitrary local path. A
  flake input is the pure method to give Nix a second directory. The override does not change `flake.lock`.
- **Default:** `path:/private/var/empty`, an empty directory that macOS always has. An empty input
  means "use this directory". Nix 2.24 does not accept a relative path for this, and `/var` is a
  symbolic link. This default exists only on macOS. A Linux system needs a different empty path.
- **Limit:** For a subdirectory of a git repository, the detectors read the repository root. Nix
  ignores the `dir` parameter for a non-flake input.
- **Alternative:** `--impure` with an environment variable. Not permitted by the constraints.

### D24. The list of projects is a local, git-ignored file

- **Decision:** `hrns add <path> [name]` writes `name<TAB>path` to `.hrns-projects` in the directory
  of the environment. `hrns shell <name>` reads it at run time. Nix evaluation does not read it.
- **Reason:** The paths are specific to one machine, so they must not be committed. A run-time
  file needs no change to the flake, and evaluation stays pure.
- **Result:** If `nix/settings.nix` has no repository list, `hrns up` watches the `origin` remote
  of the current code directory and of each project in the list.
- **Alternative:** A `projects` table in `nix/settings.nix`. Not selected: it commits local paths,
  and each new project would need a file edit.
