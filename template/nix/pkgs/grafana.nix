# Grafana: the official prebuilt release archive.
#
# Why not the nixpkgs package: the binary cache has no aarch64-darwin build of
# the nixpkgs Grafana, so nixpkgs would compile it (a long build with a large
# download). The official archive has the same version and includes the
# Prometheus, Loki and Tempo data sources (data/plugins-bundled).
#
# The executable is not changed: strip and fixup are off, so the ad hoc code
# signature stays valid.
#
# To update: read https://grafana.com/api/grafana/versions/<version>/packages
# for the `url` of the darwin arm64 package (it contains a build number), then
#   nix store prefetch-file <url>
{
  lib,
  stdenvNoCC,
  fetchurl,
}:
let
  version = "13.3.2";

  sources = {
    aarch64-darwin = {
      url = "https://dl.grafana.com/grafana/release/${version}/grafana_${version}_44555861735_darwin_arm64.tar.gz";
      hash = "sha256-KwScymqyDLgQAm2gEe0nQnhwQBsS0hf9qUIwgXoiPes=";
    };
  };

  system = stdenvNoCC.hostPlatform.system;
  source = sources.${system} or (throw "grafana: no pinned release archive for ${system}. Add one to nix/pkgs/grafana.nix.");
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "grafana";
  inherit version;

  src = fetchurl { inherit (source) url hash; };

  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/grafana $out/bin
    cp -R bin conf data public plugins-bundled LICENSE NOTICE.md VERSION $out/share/grafana/
    ln -s $out/share/grafana/bin/grafana $out/bin/grafana
    runHook postInstall
  '';

  # `grafana server --homepath <homepath>`
  passthru.homepath = "${finalAttrs.finalPackage}/share/grafana";

  meta = {
    description = "Grafana (official prebuilt release)";
    homepage = "https://grafana.com";
    license = lib.licenses.agpl3Only;
    platforms = builtins.attrNames sources;
    mainProgram = "grafana";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
