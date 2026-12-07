# Rust: rust-toolchain.toml or rust-toolchain, then `rust-version` in Cargo.toml.
#
# nixpkgs has only one Rust version. Exact versions come from the
# `rust-overlay` flake input (`pkgs.rust-bin`), which has every stable release.
# For this detector the correction is `nix flake update rust-overlay`.
#
# Extension point: add analysis tools (for example `cargo-modules`) to
# `extras` below. Build them with `pkgs.makeRustPlatform { cargo = toolchain; rustc = toolchain; }`.
{
  root,
  pkgs,
  lib,
  tc,
  ...
}:
let
  update = "rust-overlay";

  # Both file names are valid for rustup. The old name can hold TOML or one channel name.
  parseFile =
    name:
    let
      text = tc.read root name;
      isToml = tc.findLine "([[]toolchain[]]).*" text != null;
    in
    if text == null then
      null
    else if isToml then
      (builtins.fromTOML text).toolchain or { } // { file = name; }
    else
      {
        channel = tc.firstWord text;
        file = name;
      };
  new = parseFile "rust-toolchain.toml";
  old = parseFile "rust-toolchain";
  spec = if new != null then new else old;
  channel = spec.channel or "stable";

  cargoText = tc.read root "Cargo.toml";
  cargo = if cargoText == null then { } else builtins.fromTOML cargoText;
  msrvRaw = (cargo.package or { }).rust-version or null;
  msrv = if builtins.isString msrvRaw then msrvRaw else ((cargo.workspace or { }).package or { }).rust-version or null;
  msrvSource = if msrv == null then null else tc.rangeFrom "Cargo.toml (rust-version)" ">=${msrv}";

  stable = map (v: {
    version = v;
    package = pkgs.rust-bin.stable.${v};
  }) (lib.filter (v: builtins.match "[0-9]+\\.[0-9]+\\.[0-9]+" v != null) (builtins.attrNames pkgs.rust-bin.stable));

  dated = builtins.match "(nightly|beta)-([0-9]{4}-[0-9]{2}-[0-9]{2})" channel;

  # Result: { package (a rust-bin release set); required; selected; source; }
  sel =
    if spec != null && new != null && old != null && (new.channel or "stable") != (old.channel or "stable") then
      tc.conflict {
        tool = "rust";
        a = {
          file = "rust-toolchain.toml";
          value = new.channel or "stable";
        };
        b = {
          file = "rust-toolchain";
          value = old.channel or "stable";
        };
      }
    else if spec == null || tc.numeric channel != null then
      # A version number, or only Cargo.toml.
      tc.select {
        tool = "rust";
        inherit update;
        sources = [
          (if spec == null then null else tc.pinFrom "rust" spec.file channel)
          msrvSource
        ];
        available = stable;
        granularity = 2;
        exact = true;
      }
    else if dated != null then
      let
        kind = builtins.elemAt dated 0;
        date = builtins.elemAt dated 1;
        set = pkgs.rust-bin.${kind};
      in
      if set ? ${date} then
        {
          package = set.${date};
          required = channel;
          selected = channel;
          source = spec.file;
        }
      else
        tc.fail {
          tool = "rust";
          inherit update;
          headline = "${spec.file} requires Rust ${channel}, but the pinned rust-overlay does not have it.";
          file = spec.file;
          required = channel;
          available = [ ];
        }
    else if lib.elem channel [ "stable" "beta" "nightly" ] then
      let
        release = pkgs.rust-bin.${channel}.latest;
        version = release.default.version;
      in
      if channel == "stable" && msrv != null && !(tc.satisfies version ">=${msrv}") then
        tc.fail {
          tool = "rust";
          inherit update;
          headline = "Cargo.toml requires Rust ${msrv} or newer, but the newest stable Rust in the pinned rust-overlay is ${version}.";
          file = "Cargo.toml (rust-version)";
          required = ">=${msrv}";
          available = stable;
        }
      else
        {
          package = release;
          required = "${channel} (the newest ${channel} release in the pinned rust-overlay)";
          selected = version;
          source = spec.file;
        }
    else
      throw ''

        toolchain error (rust): cannot read the channel.
          file:       ${spec.file}
          required:   ${channel}
          correction: use a version ("1.84.1"), "stable", "beta", "nightly", or a dated channel ("nightly-2026-01-15").
      '';

  # Profile, components and targets from the toolchain file.
  profile = spec.profile or "default";
  base = sel.package.${profile} or (throw "toolchain error (rust): ${spec.file} has the unknown profile \"${profile}\".");
  toolchain =
    if spec == null then
      sel.package.default
    else if (spec.components or [ ]) == [ ] && (spec.targets or [ ]) == [ ] then
      base
    else
      base.override {
        extensions = spec.components or [ ];
        targets = spec.targets or [ ];
      };

  matched = spec != null || msrv != null;
  extras = [ ];
in
{
  claims = [ "rust" ];
  packages = if !matched then [ ] else [ toolchain ] ++ extras;
  tools = if !matched then [ ] else [ (tc.toolEntry "rust" sel) ];
}
