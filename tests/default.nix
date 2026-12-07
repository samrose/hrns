# Tests for this repository. `nix flake check` runs them.
{
  pkgs,
  template,
}:
let
  lib = pkgs.lib;
  dir = ./fixtures/toolchains;
  names = builtins.attrNames (lib.filterAttrs (_: t: t == "directory") (builtins.readDir dir));

  fixtures = lib.genAttrs names (name: template.lib.detect pkgs (dir + "/${name}"));

  # One evaluation test for each fixture. `expect.json` in the fixture says
  # if detection must succeed, and which version line each tool must get.
  result =
    name:
    let
      expect = builtins.fromJSON (builtins.readFile (dir + "/${name}/expect.json"));
      got = fixtures.${name};
      run = builtins.tryEval (builtins.deepSeq (map (t: t.selected) got.tools ++ map (p: p.outPath) got.packages) true);
      selected = lib.listToAttrs (map (t: lib.nameValuePair t.name t.selected) got.tools);
      wrong = lib.filterAttrs (tool: want: !(lib.hasPrefix want (selected.${tool} or "<not detected>"))) (expect.selected or { });
      extra = lib.filter (t: !(expect.selected or { } ? ${t})) (builtins.attrNames selected);
      unmanaged = map (u: u.name) got.unmanaged;
    in
    if !expect.ok then
      (if run.success then "FAIL ${name}: an error was expected, but detection succeeded" else "ok   ${name}: fails as expected")
    else if !run.success then
      "FAIL ${name}: detection failed (see `nix eval .#fixtures.${pkgs.stdenv.hostPlatform.system}.${name}.summary`)"
    else if wrong != { } then
      "FAIL ${name}: expected ${builtins.toJSON expect.selected}, selected ${builtins.toJSON selected}"
    else if extra != [ ] then
      "FAIL ${name}: tools that were not expected: ${toString extra}"
    else if (expect.unmanaged or [ ]) != unmanaged then
      "FAIL ${name}: expected unmanaged ${builtins.toJSON (expect.unmanaged or [ ])}, got ${builtins.toJSON unmanaged}"
    else
      "ok   ${name}: ${builtins.toJSON selected}";

  results = map result names;
  failed = lib.filter (lib.hasPrefix "FAIL") results;
in
{
  inherit fixtures;

  # One shell for each fixture that must succeed: `nix develop .#fixture-go`.
  shells = lib.listToAttrs (
    map (name: lib.nameValuePair "fixture-${name}" (template.lib.shellFor pkgs (dir + "/${name}"))) (
      lib.filter (name: (builtins.fromJSON (builtins.readFile (dir + "/${name}/expect.json"))).ok) names
    )
  );

  # The lock file that `nix flake init` copies must pin the same inputs as
  # the lock file that these tests use.
  checks.template-lock =
    if builtins.readFile ../flake.lock != builtins.readFile ../template/flake.lock then
      throw "template/flake.lock differs from flake.lock. Run: cp flake.lock template/flake.lock"
    else
      pkgs.runCommand "template-lock" { } "touch $out";

  # The starter model of the template is valid (the root copy can differ).
  checks.template-architecture = (import ../template/nix/checks.nix { inherit pkgs; root = ../template; }).architecture;

  checks.toolchain-detectors =
    if failed != [ ] then
      throw "toolchain detector tests failed:\n${lib.concatStringsSep "\n" failed}"
    else
      pkgs.runCommand "toolchain-detectors" { } ''
        cat > $out <<'REPORT'
        ${lib.concatStringsSep "\n" results}
        REPORT
      '';
}
