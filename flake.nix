{
  description = "NixOS multi-machine configuration";

  # Binary caches for faster package downloads.
  # The nixdots key signs the cache published by publish-cache.yml, the localhost
  # substituter belongs to services.nixcache-proxy, so CI never reaches for a
  # proxy that only exists on NixOS hosts.
  nixConfig = {
    extra-substituters = [
      "https://cache.lantian.pub/lantian"
    ];
    extra-trusted-public-keys = [
      "lantian:WVGO7vsRMSEN+h7Lp7kv6SAmrkEXgUGbbXm7jMDjBuQ="
      "rodrig20-nixdots:PheRyVacx5PaOnubgBCXRjecrLEvXnlCmZYN/IPOEB4="
    ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    impermanence = {
      url = "github:nix-community/impermanence";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    gaze = {
      url = "github:GunduLabs/gaze/v0.7.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    zen-browser = {
      url = "github:0xc000022070/zen-browser-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-cachyos-kernel = {
      url = "github:xddxdd/nix-cachyos-kernel/release";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # GHCR-backed binary cache, pinned to the rev lib/cache/ and proxy/ came from.
    nixcache-oci = {
      url = "github:cmspam/nixcache-oci/838bed6046ff2f0428b49485ebd07269cd0fc399";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    stylix = {
      url = "github:nix-community/stylix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Tinted Themes (base16) scheme collection, shared with the Stylix input above
    tinted-schemes = {
      url = "github:tinted-theming/schemes";
      flake = false;
    };

    # ADHD-friendly output style skill for OpenCode.
    i-have-adhd = {
      url = "github:ayghri/i-have-adhd/v0.5.0";
      flake = false;
    };

    # Official Anthropic agent skills collection. Pinned in flake.lock, update with `nix flake update anthropics-skills`.
    anthropics-skills = {
      url = "github:anthropics/skills";
      flake = false;
    };

    # Prebuilt nix-index database for comma/nix-locate.
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Google Antigravity CLI and apps
    antigravity-nix = {
      url = "github:jacopone/antigravity-nix/v2.43.1-4643048328658944";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { self, nixpkgs, ... }@inputs:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};

      # Package overrides for flake inputs, so modules keep using
      # `inputs.<name>.packages.<system>` unchanged.
      patchedInputs = import ./overrides { inherit inputs; };

      hosts = builtins.filter (x: x != null) (
        map (name:
          if (builtins.readDir ./hosts).${name} == "directory" then name else null
        ) (builtins.attrNames (builtins.readDir ./hosts))
      );

      installHost = pkgs.writeShellApplication {
        name = "install-host";
        runtimeInputs = with pkgs; [
          coreutils
          util-linux
          gawk
          gnugrep
          gnused
          git
          nixos-install-tools
          disko
          sbctl
          cryptsetup
          jq
        ];
        text = ''
          export NIXDOTS_FLAKE="''${NIXDOTS_FLAKE:-${self}}"
          exec ${pkgs.bash}/bin/bash ${./scripts/install-host.sh} "$@"
        '';
      };
    in
    {
      templates = {
        base = {
          path = ./templates/base;
          description = "Base project dev shell for compilers/parsers and general development";
        };
        python = {
          path = ./templates/python;
          description = "Python 3.12 with uv, ruff, mypy, pytest, debugpy, optional poetry";
        };
        rust = {
          path = ./templates/rust;
          description = "Rust with cargo, rust-analyzer, rustfmt, clippy, cargo-audit";
        };
        c = {
          path = ./templates/c;
          description = "C/C++ with clang, cmake, clangd, clang-format, gdb, lldb, bear";
        };
        latex = {
          path = ./templates/latex;
          description = "LaTeX with texlive, latexmk, latexindent, chktex, texlab, biber";
        };
        docker = {
          path = ./templates/docker;
          description = "Docker with docker, docker-compose, buildx, dive, hadolint, crane";
        };
        android = {
          path = ./templates/android;
          description = "Android with SDK, Gradle, Kotlin, ktlint, detekt, kotlin-language-server";
        };
        node = {
          path = ./templates/node;
          description = "Node.js 22 with pnpm, biome, typescript, typescript-language-server, vitest";
        };
        nix = {
          path = ./templates/nix;
          description = "Nix with nil, nixpkgs-fmt, statix, nixos-options, nixpkgs-review";
        };
      };

      packages.${system}.install-host = installHost;

      apps.${system} = {
        install = {
          type = "app";
          program = "${installHost}/bin/install-host";
          meta.description = "Destructive installer for a nixdots host (disko + secure boot + agenix + nixos-install)";
        };
        install-host = {
          type = "app";
          program = "${installHost}/bin/install-host";
          meta.description = "Alias for install";
        };
      };

      nixosConfigurations = builtins.listToAttrs (
        map (host: {
          name = host;
          value = nixpkgs.lib.nixosSystem {
            inherit system;

            specialArgs = { inputs = patchedInputs; inherit self; };

            modules = [
              (./hosts + "/${host}" + "/configuration.nix")

              ./modules/system-modules.nix

              inputs.impermanence.nixosModules.impermanence
              inputs.disko.nixosModules.disko
              inputs.home-manager.nixosModules.home-manager
              {
                home-manager.useGlobalPkgs = true;
                home-manager.useUserPackages = true;
                home-manager.backupFileExtension = "bak";
                home-manager.overwriteBackup = true;
                home-manager.extraSpecialArgs = { inputs = patchedInputs; };
                home-manager.sharedModules = [ inputs.agenix.homeManagerModules.default ];
              }

              inputs.stylix.nixosModules.stylix
              inputs.nix-index-database.nixosModules.default
            ];
          };
        }) hosts
      );
    };
}
