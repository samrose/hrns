# The development shell: detected toolchains, the pinned tools, and `stack`.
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
    services.stack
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
      STACK_GRAFANA_URL
      STACK_LOKI_URL
      STACK_TEMPO_URL
      STACK_PROMETHEUS_URL
      STACK_STRUCTURIZR_URL
      STACK_KANDEV_URL
      ;

    shellHook = ''
      ${lib.concatMapStringsSep "\n" (l: "echo ${lib.escapeShellArg l}") toolchains.summary}
      echo "services: 'stack up' starts them, 'stack down' stops them, 'stack urls' shows the addresses."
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
