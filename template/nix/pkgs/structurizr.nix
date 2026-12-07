# Structurizr: the C4 architecture model as text, with diagrams in a browser.
#
# This is the prebuilt `.war` file from the versioned download address, with a
# `structurizr` command that runs it on a pinned Java 21 (the required version).
#
# Commands: `structurizr local <dir>`, `structurizr validate -workspace <file>`,
# `structurizr inspect -workspace <file> -severity error`,
# `structurizr export -workspace <file> -format <format> -output <dir>`.
#
# Java options (for example the port) go in STRUCTURIZR_JAVA_OPTS:
#   STRUCTURIZR_JAVA_OPTS="-Dserver.port=8200 -Dserver.address=127.0.0.1" structurizr local <dir>
#
# License: the source code is Apache-2.0. The prebuilt file also contains a
# closed part (the `server` command and an EULA), so the package is marked
# unfree and is named in the `unfree` list of nix/default.nix.
#
# To update: change `version`, then get the hash with
#   nix store prefetch-file https://download.structurizr.com/structurizr-<version>.war
{
  lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
  temurin-bin-21,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "structurizr";
  version = "2026.10.26";

  src = fetchurl {
    url = "https://download.structurizr.com/structurizr-${finalAttrs.version}.war";
    hash = "sha256-SVRDUX3CGGCHwywuttdiqaJlyN6r5QmwctSb6o0wSaQ=";
  };

  dontUnpack = true;
  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/structurizr $out/bin
    cp $src $out/share/structurizr/structurizr.war
    makeWrapper ${temurin-bin-21}/bin/java $out/bin/structurizr \
      --add-flags "--enable-native-access=ALL-UNNAMED" \
      --add-flags "\''${STRUCTURIZR_JAVA_OPTS:-}" \
      --add-flags "-jar $out/share/structurizr/structurizr.war"
    runHook postInstall
  '';

  passthru.jdk = temurin-bin-21;

  meta = {
    description = "Structurizr (C4 model as code): local viewer, validate, inspect, export";
    homepage = "https://docs.structurizr.com";
    license = [
      lib.licenses.asl20
      lib.licenses.unfree
    ];
    platforms = temurin-bin-21.meta.platforms;
    mainProgram = "structurizr";
    sourceProvenance = [ lib.sourceTypes.binaryBytecode ];
  };
})
