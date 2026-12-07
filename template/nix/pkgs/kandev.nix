# Kandev: the task board that runs agents in git worktrees.
#
# This is the prebuilt release archive ("standard" variant). It holds two
# executables, `kandev` and the host `agentctl`, and `remote-helpers.json`.
# The web page is inside the `kandev` executable.
#
# The executables are not changed: strip and fixup are off, so the ad hoc
# code signature from the Go linker stays valid.
#
# To update: change `version`, then get each hash with
#   nix store prefetch-file https://github.com/kdlbs/kandev/releases/download/v<version>/<asset>
{
  lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
}:
let
  version = "0.107.0";

  # One entry for each system. The asset names are those of the release page.
  sources = {
    aarch64-darwin = {
      asset = "kandev-macos-arm64.tar.gz";
      hash = "sha256-E01hS3629IRZ9jwxy/BQb47w0f0zMB2cAbX6LN7YsEI=";
    };
  };

  system = stdenvNoCC.hostPlatform.system;
  source = sources.${system} or (throw "kandev: no pinned release asset for ${system}. Add one to template/nix/pkgs/kandev.nix.");
in
stdenvNoCC.mkDerivation {
  pname = "kandev";
  inherit version;

  src = fetchurl {
    url = "https://github.com/kdlbs/kandev/releases/download/v${version}/${source.asset}";
    inherit (source) hash;
  };

  sourceRoot = "kandev";
  nativeBuildInputs = [ makeWrapper ];

  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/libexec/kandev $out/bin
    cp -R bin remote-helpers.json $out/libexec/kandev/
    makeWrapper $out/libexec/kandev/bin/kandev $out/bin/kandev \
      --set KANDEV_BUNDLE_DIR $out/libexec/kandev \
      --set KANDEV_VERSION v${version}
    runHook postInstall
  '';

  meta = {
    description = "AI kanban board that runs coding agents in git worktrees";
    homepage = "https://github.com/kdlbs/kandev";
    license = lib.licenses.agpl3Only;
    platforms = builtins.attrNames sources;
    mainProgram = "kandev";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
