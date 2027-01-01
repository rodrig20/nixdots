# Node.js/TypeScript project flake with pnpm, biome, typescript
{
  description = "Node.js/TypeScript project flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Optional: node2nix for reproducible node_modules
    # node2nix.url = "github:nix-community/node2nix";
    # node2nix.inputs.nixpkgs.follows = "nixpkgs";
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
              nodejs_22
              pnpm
              # Linting/formatting (biome is fast, all-in-one)
              biome
              # Alternative: eslint + prettier
              # eslint
              # prettier
              # TypeScript
              typescript
              typescript-language-server
              # Testing
              vitest
              # Optional: nx, turbo, etc.
              # nx
              # turbo
            ];
            # Node env
            NODE_ENV = "development";
            PNPM_HOME = "${pkgs.pnpm}/bin";
            PATH = "${pkgs.pnpm}/bin:${PATH}";
            shellHook = ''
              # Enable pnpm bash completion
              source <(pnpm completion bash 2>/dev/null) 2>/dev/null || true
              # Corepack (if using yarn/npm instead)
              # corepack enable
            '';
          };

          # Alternative: node2nix shell (uncomment node2nix input above)
          # node2nix = pkgs.node2nix.mkShell {
          #   packageJson = ./package.json;
          # };

          # Minimal: just Node + pnpm
          minimal = pkgs.mkShell {
            packages = with pkgs; [
              nodejs_22
              pnpm
            ];
            PNPM_HOME = "${pkgs.pnpm}/bin";
            PATH = "${pkgs.pnpm}/bin:${PATH}";
          };

          # With Yarn instead of pnpm
          yarn = pkgs.mkShell {
            packages = with pkgs; [
              nodejs_22
              yarn
              biome
              typescript
              typescript-language-server
              vitest
            ];
            PATH = "${pkgs.yarn}/bin:${PATH}";
          };
        });

      packages = forAllSystems (system: {
        default = pkgsFor system.runCommand "dummy" {} "echo 'Add your package here'";
      });
    };
}