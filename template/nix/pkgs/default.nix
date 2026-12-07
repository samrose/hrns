# The pinned packages that nixpkgs does not supply.
{ pkgs }:
{
  kandev = pkgs.callPackage ./kandev.nix { };
  structurizr = pkgs.callPackage ./structurizr.nix { };
  structurizr-mcp = pkgs.callPackage ./structurizr-mcp.nix { };
  grafana = pkgs.callPackage ./grafana.nix { };
  ci-log-collector = pkgs.callPackage ./ci-log-collector.nix { };
}
