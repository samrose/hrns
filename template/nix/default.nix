# Entry point of the template. The project's flake.nix calls this function.
#
#   root:    the project root (a path). The detectors read version files from it.
#   systems: the list of systems to build for.
{
  nixpkgs,
  rust-overlay,
  root,
  systems,
}:
let
  lib = nixpkgs.lib;

  # Unfree packages that the shell is permitted to use. Nothing else unfree evaluates.
  unfree = [ "claude-code" ];

  pkgsFor =
    system:
    import nixpkgs {
      inherit system;
      overlays = [ rust-overlay.overlays.default ];
      config.allowUnfreePredicate = pkg: lib.elem (lib.getName pkg) unfree;
    };

  forAll = f: lib.genAttrs systems (system: f (pkgsFor system));
in
{
  # Exposed so that tests and other flakes can run the detectors on any directory.
  lib = {
    inherit pkgsFor;
    detect = pkgs: dir: import ./toolchains { inherit pkgs; root = dir; };
  };

  devShells = forAll (pkgs: {
    default = import ./shell.nix { inherit pkgs root; };
  });
}
