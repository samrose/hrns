# The development shell: detected toolchains, the pinned tools, and `hrns`.
{
  pkgs,
  root,
  extraPackages ? [ ],
}:
let
  lib = pkgs.lib;
  settings = import ./settings.nix;
  toolchains = import ./toolchains { inherit pkgs root; };
  pinned = import ./pkgs { inherit pkgs; };
  services = import ./services { inherit pkgs settings pinned; };

  tools = [
    # The four functions.
    services.hrns
    pinned.kandev
    pinned.structurizr
    pinned.structurizr-mcp
    pinned.ci-log-collector
    pkgs.process-compose
    pkgs.opentelemetry-collector-contrib
    pkgs.prometheus
    pkgs.tempo
    pkgs.grafana-loki
    pinned.grafana
    # Agents and GitHub.
    pkgs.claude-code
    pkgs.gh
    pkgs.git
    # Containers: the client and the runtime. `colima start` starts the runtime.
    pkgs.docker-client
    pkgs.colima
    # Shell loading in each worktree.
    pkgs.direnv
    pkgs.nix-direnv
    # For queries against the store APIs.
    pkgs.curl
    pkgs.jq
  ];
in
pkgs.mkShellNoCC (
  {
    packages = toolchains.packages ++ tools ++ extraPackages;

    # Addresses for agents and scripts. .mcp.json reads STRUCTURIZR_MCP_URL.
    inherit (services.urls)
      STRUCTURIZR_MCP_URL
      HRNS_GRAFANA_URL
      HRNS_LOKI_URL
      HRNS_TEMPO_URL
      HRNS_PROMETHEUS_URL
      HRNS_STRUCTURIZR_URL
      HRNS_KANDEV_URL
      ;

    shellHook = ''
      ${lib.concatMapStringsSep "\n" (l: "echo ${lib.escapeShellArg l}") toolchains.summary}
      if [ -n "''${HRNS_PROJECT:-}" ]; then
        echo "project: $HRNS_PROJECT (the toolchain comes from its git-tracked version files)"
        cd "$HRNS_PROJECT"
      fi
      echo "services: 'hrns up' starts them, 'hrns down' stops them, 'hrns urls' shows the addresses."
    '';

    passthru = {
      inherit
        toolchains
        pinned
        services
        settings
        ;
    };
  }
  // toolchains.env
)
