# Go: go.mod (`go` line, and `toolchain` line if present), then .tool-versions.
#
# The `toolchain` line is the version to use. If it is present, the `go` line
# is only the minimum. GOTOOLCHAIN=local stops `go` from downloading a
# different toolchain at run time.
#
# Optional analysis tool: if `.go-arch-lint.yml` is git-tracked, the shell gets
# `go-arch-lint`, built with the same Go that the detector selected.
{
  root,
  pkgs,
  lib,
  tc,
  ...
}:
let
  text = tc.read root "go.mod";
  tv = tc.toolVersions root;

  goLine = if text == null then null else tc.findLine "go[[:space:]]+([0-9]+(\\.[0-9]+)*)([[:space:]]*//.*)?" text;
  toolchainLine = if text == null then null else tc.findLine "toolchain[[:space:]]+go([0-9]+(\\.[0-9]+)*)([^0-9.].*)?" text;

  goVersion =
    if goLine == null then
      throw ''

        toolchain error (go): go.mod has no `go` line.
          file:       go.mod
          correction: add a line such as `go 1.26` to go.mod.
      ''
    else
      builtins.head goLine;

  modSources =
    if text == null then
      [ ]
    else if toolchainLine != null then
      [
        (tc.pinFrom "go" "go.mod (toolchain line)" (builtins.head toolchainLine))
        (tc.rangeFrom "go.mod (go line)" ">=${goVersion}")
      ]
    else
      [ (tc.pinFrom "go" "go.mod" goVersion) ];

  sel = tc.select {
    tool = "go";
    sources = modSources ++ [ (tc.pinFrom "go" ".tool-versions" (tv.golang or tv.go or null)) ];
    available = tc.availableFrom pkgs "go_1_[0-9]+";
    granularity = 2;
  };

  # Extension point: analysis tools, built with the selected compiler.
  # The nixpkgs package takes its builder under a name that holds the Go
  # version (for example `buildGo127Module`). The name is found here, so that
  # a nixpkgs update does not break the override.
  builderArg = lib.findFirst (n: builtins.match "buildGo[0-9]*Module" n != null) (throw "toolchain error (go): cannot find the Go builder argument of the nixpkgs go-arch-lint package.") (
    builtins.attrNames (lib.functionArgs pkgs.go-arch-lint.override)
  );
  archLint = pkgs.go-arch-lint.override {
    ${builderArg} = pkgs.buildGoModule.override { go = sel.package; };
  };
  extras = lib.optional (tc.exists root ".go-arch-lint.yml") archLint;
in
{
  claims = [
    "golang"
    "go"
  ];
  packages = if sel == null then [ ] else [ sel.package ] ++ extras;
  tools = if sel == null then [ ] else [ (tc.toolEntry "go" sel) ];
  env = if sel == null then { } else { GOTOOLCHAIN = "local"; };
}
