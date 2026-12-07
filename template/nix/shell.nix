# The development shell: detected toolchains plus the shared tools.
{
  pkgs,
  root,
}:
let
  lib = pkgs.lib;
  toolchains = import ./toolchains { inherit pkgs root; };
in
pkgs.mkShellNoCC (
  {
    packages = toolchains.packages;

    shellHook = ''
      ${lib.concatMapStringsSep "\n" (l: "echo ${lib.escapeShellArg l}") toolchains.summary}
    '';

    passthru = { inherit toolchains; };
  }
  // toolchains.env
)
