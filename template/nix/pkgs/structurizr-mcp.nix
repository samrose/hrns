# Structurizr MCP server: an HTTP server that gives Structurizr DSL tools
# (parse, validate, inspect, export to Mermaid and PlantUML) to an agent.
#
# This is built from source. Upstream does not publish a jar or a war of the
# MCP server, so there is no release file to download.
#
# The build has two steps. The first step downloads all Maven dependencies
# into one fixed-output derivation, pinned by `mvnHash`. The second step
# builds offline from that download. Maven builds only the `structurizr-mcp`
# module and the modules it needs (`-am -pl structurizr-mcp`). The tests are
# off in the two steps, so the two steps resolve the same dependencies.
#
# The `structurizr-mcp` command starts the server with the pinned JDK 21.
# Set STRUCTURIZR_MCP_JAVA_OPTS to give JVM options, for example
#   STRUCTURIZR_MCP_JAVA_OPTS="-Dserver.port=3000 -Dserver.address=127.0.0.1"
# The default port is 8080. The endpoint is `POST /mcp`.
#
# To update:
#   1. Change `version` to the new upstream tag (without the `v`).
#   2. Set `hash` to "" and build. Copy the `got:` hash from the error.
#   3. Set `mvnHash` to "" and build. Copy the `got:` hash from the error.
#   4. If upstream changed `app.revision` in structurizr-mcp/pom.xml, change
#      `warVersion` to the same value.
{
  lib,
  fetchFromGitHub,
  maven,
  temurin-bin-21,
  runtimeShell,
}:
let
  jdk = temurin-bin-21;

  # Maven runs on the same JDK that runs the server.
  maven' = maven.override { jdk_headless = jdk; };

  # The version of the war file. It is not the version of the upstream tag.
  warVersion = "1.0.0";
in
maven'.buildMavenPackage rec {
  pname = "structurizr-mcp";
  version = "2026.10.26";

  src = fetchFromGitHub {
    owner = "structurizr";
    repo = "structurizr";
    tag = "v${version}";
    hash = "sha256-OHa5QYhIneLnLQMYMwQOI2IhqCsDYIuJTLK7JSL2ADE=";
  };

  mvnHash = "sha256-tJQkwyeSfFcK2dBw/xm5Rrn2w7j6f7bsSv8lGH0zp1A=";

  # These parameters go to the dependency download and to the offline build.
  mvnParameters = lib.escapeShellArgs [
    "-Dmaven.test.skip=true"
    "-Dproject.build.outputTimestamp=1980-01-01T00:00:02Z"
    "-am"
    "-pl"
    "structurizr-mcp"
  ];
  doCheck = false;

  installPhase = ''
    runHook preInstall

    install -Dm644 structurizr-mcp/target/structurizr-mcp-${warVersion}.war \
      $out/share/structurizr-mcp/structurizr-mcp.war

    mkdir -p $out/bin
    cat > $out/bin/structurizr-mcp <<EOF
    #!${runtimeShell}
    # STRUCTURIZR_MCP_JAVA_OPTS has no quotes: the shell splits it into options.
    exec ${jdk}/bin/java --enable-native-access=ALL-UNNAMED \''${STRUCTURIZR_MCP_JAVA_OPTS:-} \\
      -jar $out/share/structurizr-mcp/structurizr-mcp.war "\$@"
    EOF
    chmod +x $out/bin/structurizr-mcp

    runHook postInstall
  '';

  meta = {
    description = "MCP server for the Structurizr DSL (parse, validate, inspect, export)";
    homepage = "https://github.com/structurizr/structurizr";
    license = lib.licenses.asl20;
    mainProgram = "structurizr-mcp";
    platforms = lib.platforms.darwin ++ lib.platforms.linux;
    sourceProvenance = [
      lib.sourceTypes.fromSource
      lib.sourceTypes.binaryBytecode
    ];
  };
}
