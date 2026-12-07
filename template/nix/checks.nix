# Checks that `nix flake check` runs in a project that uses the template.
{
  pkgs,
  root,
}:
let
  lib = pkgs.lib;
  settings = import ./settings.nix;
  pinned = import ./pkgs { inherit pkgs; };
  services = import ./services { inherit pkgs settings pinned; };
  workspace = root + "/docs/architecture/workspace.dsl";
in
{
  # The log collector's unit tests run in its build.
  ci-log-collector = pinned.ci-log-collector;

  # The Collector accepts the committed configuration (both files).
  otelcol-config =
    pkgs.runCommand "otelcol-config-check"
      (
        {
          nativeBuildInputs = [ pkgs.opentelemetry-collector-contrib ];
          GITHUB_TOKEN = "check";
          GITHUB_WEBHOOK_SECRET = "";
          STACK_GITHUB_OWNER = "example";
          STACK_GITHUB_SEARCH_QUERY = "repo:example/example";
          STACK_GITHUB_SCRAPE_INTERVAL = settings.github.scrapeInterval;
        }
        // lib.mapAttrs' (n: v: lib.nameValuePair "STACK_PORT_${lib.toUpper (lib.concatMapStrings (c: if lib.toUpper c == c && lib.toLower c != c then "_${c}" else c) (lib.stringToCharacters n))}" (toString v)) settings.ports
      )
      ''
        otelcol-contrib validate --config=${../observability/otelcol.yaml}
        otelcol-contrib validate --config=${../observability/otelcol.yaml} --config=${../observability/otelcol-scrape.yaml}
        touch $out
      '';

  # The process-compose definition is valid.
  services-config = pkgs.runCommand "services-config-check" { nativeBuildInputs = [ pkgs.process-compose ]; } ''
    export HOME=$TMPDIR STACK_ROOT=$TMPDIR
    process-compose up --config ${services.composeFile} --dry-run --disable-dotenv --no-server
    touch $out
  '';
}
// lib.optionalAttrs (builtins.pathExists workspace) {
  # The architecture model is valid and has no inspection errors.
  architecture = pkgs.runCommand "architecture-check" { nativeBuildInputs = [ pinned.structurizr ]; } ''
    export HOME=$TMPDIR
    cp -R ${root + "/docs/architecture"} model
    chmod -R u+w model
    structurizr validate -workspace model/workspace.dsl
    structurizr inspect -workspace model/workspace.dsl -severity error
    touch $out
  '';
}
