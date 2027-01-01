# Docker project flake with docker, docker-compose, buildx, dive, hadolint
{
  description = "Docker project flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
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
              # Docker engine & CLI
              docker
              docker-compose
              # BuildKit / buildx
              docker-buildx
              # Image analysis
              dive
              # Lint Dockerfiles
              hadolint
              # Container runtime inspection
              ctop
              # Registry tools
              crane
              skopeo
              # Optional: Podman (alternative)
              # podman
              # podman-compose
              # Optional: Containerd/nerdctl
              # containerd
              # nerdctl
              # Optional: Kubernetes local
              # kind
              # k3d
              # Optional: Dev containers
              # devcontainer
            ];
            # Environment
            DOCKER_BUILDKIT = "1";
            COMPOSE_DOCKER_CLI_BUILD = "1";
            shellHook = ''
              # Enable docker/bash completions
              source <(docker completion bash 2>/dev/null) 2>/dev/null || true
              source <(docker-compose completion bash 2>/dev/null) 2>/dev/null || true
              # Aliases
              alias d='docker'
              alias dc='docker-compose'
              alias db='docker buildx build'
              alias drm='docker rm -f $(docker ps -aq) 2>/dev/null || true'
              alias drmi='docker rmi -f $(docker images -q) 2>/dev/null || true'
            '';
          };

          # Minimal: just CLI tools, no daemon
          cli = pkgs.mkShell {
            packages = with pkgs; [
              docker
              docker-compose
              docker-buildx
              dive
              hadolint
              crane
              skopeo
            ];
          };
        });

      packages = forAllSystems (system: {
        default = pkgsFor system.runCommand "dummy" {} "echo 'Add your package here'";
      });
    };
}