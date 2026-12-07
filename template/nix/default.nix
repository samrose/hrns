# Entry point of the template. The project's flake.nix calls this function.
#
#   root:    the project root (a path). The detectors read version files from it.
#   systems: the list of systems to build for.
#   project: optional. A second directory with the code. If it is not empty,
#            the detectors read the version files from it, and not from root.
{
  project ? null,
  nixpkgs,
  rust-overlay,
  root,
  systems,
}:
let
  lib = nixpkgs.lib;

  # Unfree packages that the shell is permitted to use. Nothing else unfree evaluates.
  unfree = [
    "claude-code"
    # The prebuilt Structurizr file contains a closed part. See nix/pkgs/structurizr.nix.
    "structurizr"
  ];

  pkgsFor =
    system:
    import nixpkgs {
      inherit system;
      overlays = [ rust-overlay.overlays.default ];
      config.allowUnfreePredicate = pkg: lib.elem (lib.getName pkg) unfree;
    };

  # The directory that the toolchain detectors read.
  codeRoot = if project != null && builtins.readDir project != { } then project else root;

  forAll = f: lib.genAttrs systems (system: f (pkgsFor system));
in
{
  # Exposed so that tests and other flakes can run the detectors on any directory.
  lib = {
    inherit pkgsFor;
    detect = pkgs: dir: import ./toolchains { inherit pkgs; root = dir; };
    shellFor = pkgs: dir: import ./shell.nix { inherit pkgs; root = dir; };
  };

  devShells = forAll (pkgs: {
    default = import ./shell.nix { inherit pkgs; root = codeRoot; };
  });

  checks = forAll (pkgs: import ./checks.nix { inherit pkgs root; });

  # `nix build .#kandev`, `nix run .#hrns -- up`, and so on.
  packages = forAll (
    pkgs:
    let
      shell = import ./shell.nix { inherit pkgs root; };
    in
    shell.pinned // { inherit (shell.services) hrns; }
  );
}
