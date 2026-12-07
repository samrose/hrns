{
  description = "Nix flake template for supervised multi-agent development";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The code that the toolchain detectors read, if it is not this directory.
    # The default is an empty directory, which means "this directory".
    # `hrns shell <path>` replaces it with the code at <path>.
    project = {
      url = "path:/private/var/empty";
      flake = false;
    };
  };

  outputs =
    { nixpkgs, rust-overlay, project, ... }:
    let
      lib = nixpkgs.lib;
      # Add systems here (and in template/flake.nix).
      systems = [ "aarch64-darwin" ];

      # This repository uses the template on itself.
      self' = import ./template/nix {
        inherit nixpkgs rust-overlay systems project;
        root = ./.;
      };

      tests = lib.genAttrs systems (
        system:
        import ./tests {
          pkgs = self'.lib.pkgsFor system;
          template = self';
        }
      );
    in
    self'
    // {
      templates.default = {
        path = ./template;
        description = "Kandev, Structurizr, CI observability and detected language toolchains";
      };

      # `nix eval .#fixtures.aarch64-darwin.<name>.summary` shows what a detector
      # selects for a fixture, or its error message.
      fixtures = lib.mapAttrs (_: t: t.fixtures) tests;

      devShells = lib.genAttrs systems (system: self'.devShells.${system} // tests.${system}.shells);

      checks = lib.genAttrs systems (system: (self'.checks.${system} or { }) // tests.${system}.checks);
    };
}
