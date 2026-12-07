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
  `docs/architecture/` is linked at the next `stack up`.
- **Alternative:** Point Structurizr at `docs/architecture/` and git-ignore its files there.

### D11. `structurizr inspect` runs with `-severity error`

- **Decision:** All documented commands use `structurizr inspect ... -severity error`.
- **Reason:** In version 2026.10.26, `inspect` exits with 1 if it prints any line, also for the
  `info` and `ignore` levels. Without the option, a correct model fails the check.
