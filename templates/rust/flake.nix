# Rust project flake with cargo, rust-analyzer, clippy, rustfmt
{
  description = "Rust project flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Optional: crate2nix for better dependency management
    # crate2nix.url = "github:kolloch/crate2nix";
    # crate2nix.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    { self, nixpkgs, ... }@inputs:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
      forAllSystems = f: builtins.listToAttrs (builtins.map (system: {
        name = system;
        value = f system;
      }) systems);
      pkgsFor = system: nixpkgs.legacyPackages.${system};
    in
    {
      devShells = forAllSystems (system:
        let
          pkgs = pkgsFor system;
        in
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              rustc
              cargo
              rust-analyzer
              rustfmt
              clippy
              # Optional: cross-compilation targets
              # rustc.packages.aarch64-unknown-linux-gnu
              # Optional: cargo tools
              cargo-audit
              cargo-outdated
              cargo-tarpaulin
              # Optional: debugging
              gdb
              lldb
            ];
            # Rust-specific env
            RUST_BACKTRACE = "1";
            CARGO_TARGET_DIR = "./target";
            shellHook = ''
              # Enable cargo bash completion
              source <(cargo --completions bash 2>/dev/null) 2>/dev/null || true
            '';
          };

          # Alternative: crate2nix shell (uncomment crate2nix input above)
          # crate2nix = pkgs.crate2nix.mkShell {
          #   cargoLock = ./Cargo.lock;
          # };
        });

      packages = forAllSystems (system: {
        default = pkgsFor system.runCommand "dummy" {} "echo 'Add your package here'";
      });
    };
}