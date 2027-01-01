# Nix project flake with nil, nixpkgs-fmt, statix, nixpkgs-review
{
  description = "Nix project flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Optional: nixpkgs-unstable for nixosConfigurations
    # nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs, ... }@inputs:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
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
              # Language server for Nix
              nil
              # Formatter
              nixpkgs-fmt
              # Linter
              statix
              # NixOS module options
              nixos-options
              # Flake checker
              nix-flake-check
              # For reviewing nixpkgs PRs
              nixpkgs-review
              # For finding packages
              nix-index
              # For building
              nix-build
              # Cachix (optional)
              # cachix
            ];
            shellHook = ''
              # Enable nil bash completion
              source <(nil --completions bash 2>/dev/null) 2>/dev/null || true
            '';
          };

          # For nixos-rebuild switch --flake .#<host>
          nixos = pkgs.mkShell {
            packages = with pkgs; [
              nixos-rebuild
              nil
              nixpkgs-fmt
              statix
            ];
          };
        });

      # Example: checks for CI
      checks = forAllSystems (system: {
        fmt = pkgsFor system.nixpkgs-fmt;
        lint = pkgsFor system.statix;
      });
    };
}