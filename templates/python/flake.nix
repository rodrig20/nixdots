# Python project flake with uv/poetry, ruff, mypy, pytest
{
  description = "Python project flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Optional: poetry2nix for poetry projects
    # poetry2nix.url = "github:nix-community/poetry2nix";
    # poetry2nix.inputs.nixpkgs.follows = "nixpkgs";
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
          python = pkgs.python312;
        in
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              python
              python.packages.ruff
              python.packages.mypy
              python.packages.pytest
              python.packages.debugpy
              # Optional: poetry or uv
              # poetry
              uv
              # Optional: pre-commit
              pre-commit
            ];
            # Enable Python path for packages
            PYTHONPATH = "${python.sitePackages}";
            # Shell hook for virtualenv activation (optional)
            shellHook = ''
              export UV_PROJECT_ENVIRONMENT=.venv
              # Uncomment for poetry:
              # export POETRY_VIRTUALENVS_IN_PROJECT=true
            '';
          };

          # Alternative: poetry2nix shell (uncomment poetry2nix input above)
          # poetry = poetry2nix.mkPoetryEnv {
          #   projectDir = ./.;
          # }.env;
        });

      # Template for nix flake init -c
      packages = forAllSystems (system: {
        default = pkgsFor system.runCommand "dummy" {} "echo 'Add your package here'";
      });
    };
}