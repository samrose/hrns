# Runs every detector in this directory and merges the results.
#
# To add an ecosystem, add one file here. No other file needs a change.
# Each detector file is a function:
#
#   { root, pkgs, lib, tc, claimed, ... }:
#   {
#     claims   = [ names in .tool-versions that this detector owns ];
#     packages = [ packages for the shell ];          # [ ] if no file matched
#     tools    = [ { name; required; selected; source; } ];
#     env      = { NAME = "value"; };                 # optional
#     unmanaged = [ ];                                # optional (generic only)
#   }
{
  root,
  pkgs,
  lib ? pkgs.lib,
}:
let
  tc = import ./lib.nix { inherit lib; };

  files = lib.filter (n: lib.hasSuffix ".nix" n && n != "default.nix" && n != "lib.nix") (builtins.attrNames (builtins.readDir ./.));

  detectors = lib.listToAttrs (
    map (
      f:
      lib.nameValuePair (lib.removeSuffix ".nix" f) (
        import (./. + "/${f}") {
          inherit
            root
            pkgs
            lib
            tc
            claimed
            ;
        }
      )
    ) files
  );

  # Names in .tool-versions that a specific detector owns. The generic
  # detector ignores these names.
  claimed = lib.concatMap (d: d.claims or [ ]) (lib.attrValues detectors);

  results = lib.attrValues detectors;
  tools = lib.concatLists (lib.mapAttrsToList (eco: d: map (t: t // { ecosystem = eco; }) d.tools) detectors);
  unmanaged = lib.concatMap (d: d.unmanaged or [ ]) results;
in
{
  inherit tools unmanaged;
  packages = lib.concatMap (d: d.packages) results;
  env = lib.foldl' (acc: d: acc // (d.env or { })) { } results;

  # One line for each tool, for the shell banner.
  summary =
    (
      if tools == [ ] then
        [ "No toolchain was detected (no git-tracked version file matched a detector)." ]
      else
        map (t: "toolchain: ${t.name} ${t.selected} (${t.note or "${t.source} requires ${t.required}"})") tools
    )
    ++ map (u: "toolchain: ${u.name} ${u.version} in .tool-versions is not managed (nixpkgs has no package with that name)") unmanaged;
}
