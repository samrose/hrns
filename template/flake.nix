{
  description = "Supervised multi-agent development environment";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    # Supplies exact Rust versions. See nix/toolchains/rust.nix.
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
    import ./nix {
      inherit nixpkgs rust-overlay project;
      root = ./.;
      # Add systems here.
      systems = [ "aarch64-darwin" ];
    };
}
