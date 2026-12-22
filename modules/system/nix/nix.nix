# Nix package manager settings: flakes, GC, store optimization, daemon access
# and download robustness. Defaults keep the primary user's convenience while
# restricting daemon access to wheel; hosts opt into extra trust or larger
# buffers only when they need to.
{ config, pkgs, lib, ... }:

let
  cfg = config.systemSettings.nix;
  # Derive the host settings from the flake's nixConfig to keep one definition.
  flakeConfig = import ../../../flake.nix;
  extraSubstituters = flakeConfig.nixConfig.extra-substituters;
  extraKeys = flakeConfig.nixConfig.extra-trusted-public-keys;
in
{
  options.systemSettings.nix = {
    enable = lib.mkEnableOption "nix settings (flakes, GC, store)";

    allowedUsers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "@wheel" ];
      example = [ "*" ];
      description = ''
        Users allowed to connect to the Nix daemon. Prefix groups with `@`.
        Defaults to `[ "@wheel" ]`, matching the primary user created by
        systemSettings.users (which is in `wheel` by default), so `nix`, `nh`,
        `direnv` and `comma` keep working without giving every local/service
        account daemon access. Root is always allowed via trusted-users.
        Non-wheel accounts that need Nix must be added here or to `wheel`.
      '';
    };

    extraTrustedUsers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "@wheel" ];
      description = ''
        Extra users/groups with trusted daemon access, appended to NixOS's
        `[ "root" ]` (they can specify extra substituters, import unsigned
        store paths and bypass access checks). Prefix groups with `@`; adding
        `@wheel` is effectively equivalent to giving those users root access
        to the store, so only do it on hosts whose accounts already have
        sudo/wheel rights.
      '';
    };

    downloadBufferSize = lib.mkOption {
      type = lib.types.strMatching "[1-9][0-9]*[KMGT]?";
      default = "1M";
      example = "8M";
      description = ''
        Size of Nix's internal curl download buffer (supports K/M/G/T suffixes).
        Raise it if downloads stall on slow/high-latency links or through the
        local cache proxy. Default `"1M"` matches Nix's built-in 1 MiB default.
      '';
    };

    warnDirty = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Warn when evaluating a dirty Git/Mercurial checkout as a flake.
        Matches Nix's default; set to false to silence warnings while testing
        from an uncommitted worktree.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # Flake-only setup: channels are unused and would add out-of-lockfile state.
    nix.channel.enable = false;

    # nh clean and nix.gc.automatic are mutually exclusive (nixpkgs warns if
    # both are on). When the host opts into nh clean, it owns generation GC.
    nix.gc = {
      automatic = !(config.systemSettings.nh.clean.enable or false);
      dates = "weekly";
      options = "--delete-older-than 30d";
    };

    # Dedup store hardlinks weekly (NVMe, cheap).
    nix.optimise = {
      automatic = true;
      dates = [ "weekly" ];
    };

    nix.settings = {
      experimental-features = [ "nix-command" "flakes" ];
      max-jobs = "auto";
      substituters = extraSubstituters;
      trusted-public-keys = extraKeys;
      connect-timeout = 5;

      trusted-users = cfg.extraTrustedUsers;
      allowed-users = cfg.allowedUsers;
      download-buffer-size = cfg.downloadBufferSize;
      warn-dirty = cfg.warnDirty;
    };

    # Lower IO priority for the nix daemon
    nix.daemonIOSchedPriority = 7;

    nixpkgs.config.allowUnfree = true;
  };
}
