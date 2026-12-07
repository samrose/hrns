# The pinned packages that nixpkgs does not supply.
{ pkgs }:
{
  kandev = pkgs.callPackage ./kandev.nix { };
  structurizr = pkgs.callPackage ./structurizr.nix { };
}
