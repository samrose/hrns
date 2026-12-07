{
  description = "Supervised multi-agent development environment";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    # Supplies exact Rust versions. See nix/toolchains/rust.nix.
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { nixpkgs, rust-overlay, ... }:
    import ./nix {
      inherit nixpkgs rust-overlay;
      root = ./.;
      # Add systems here.
      systems = [ "aarch64-darwin" ];
    };
}
