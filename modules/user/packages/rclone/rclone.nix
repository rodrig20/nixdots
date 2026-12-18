# Rclone: declarative remotes + auto-mounts with agenix-managed credentials.
{ config, pkgs, lib, osConfig, ... }:

let
  cfg = config.userSettings.programs.rclone;

  # "rclone-gdrive-token.age" → "rclone-gdrive-token" (age.secrets key).
  secretName = file: lib.removeSuffix ".age" (builtins.baseNameOf file);
  enabledRemotes = lib.filterAttrs (_: remote: remote.enable) cfg.remotes;
  mountedRemotes = lib.filterAttrs (_: remote: remote.mountPoint != null) enabledRemotes;

  # Conservative hardening for user FUSE mount services. Keep network/home/FUSE
  # access working, but reduce kernel and privilege-escalation surface.
  mountServiceHardening = {
    NoNewPrivileges = true;
    PrivateTmp = true;
    PrivateDevices = true;
    ProtectClock = true;
    ProtectHostname = true;
    ProtectKernelTunables = true;
    ProtectKernelModules = true;
    ProtectKernelLogs = true;
    ProtectControlGroups = true;
    ProtectProc = "invisible";
    ProcSubset = "pid";
    RestrictSUIDSGID = true;
    RestrictNamespaces = true;
    RestrictRealtime = true;
    LockPersonality = true;
    MemoryDenyWriteExecute = true;
    SystemCallArchitectures = "native";
    # @mount is required for fusermount/rclone mount integration.
    SystemCallFilter = [ "@system-service" "~@privileged" "@mount" ];
    CapabilityBoundingSet = "";
    AmbientCapabilities = "";
    UMask = "0077";
  };
in
{
  imports = [
    ./catalog.nix
    ./options.nix
  ];

  # Rclone needs agenix enabled (credentials are .age files).
  # identityPaths are wired by modules/system/agenix.nix.
  config = lib.mkIf (cfg.enable && osConfig.systemSettings.agenix.enable) {
    home.packages = [ pkgs.rclone ];

    age.secrets = lib.listToAttrs (
      lib.concatLists (
        lib.mapAttrsToList (_: remote:
          lib.mapAttrsToList (_: file:
            lib.nameValuePair (secretName file) { file = file; }
          ) remote.secrets
        ) enabledRemotes
      )
    );

    programs.rclone = {
      enable = true;
      remotes = lib.mapAttrs (_: remote: {
        config = remote.config;
        secrets = lib.mapAttrs (_: file:
          config.age.secrets.${secretName file}.path
        ) remote.secrets;
        mounts = lib.optionalAttrs (remote.mountPoint != null) {
          "" = {
            enable = true;
            mountPoint = remote.mountPoint;
            # --allow-other only works with user_allow_other in /etc/fuse.conf
            options =
              remote.mountOptions
              // lib.optionalAttrs (osConfig.systemSettings.fuse.allowOther or false) {
                allow-other = true;
              };
          };
        };
      }) enabledRemotes;
    };

    # Harden/shape mount services per remote (HM generates rclone-mount@<name>.service).
    systemd.user.services = lib.mapAttrs' (name: remote:
      lib.nameValuePair "rclone-mount@${name}" {
        Service =
          {
            RestartSec = remote.service.restartSec;
            TimeoutStopSec = remote.service.timeoutStopSec;
          }
          // lib.optionalAttrs remote.hardening.enable mountServiceHardening;
      }
    ) mountedRemotes;
  };
}
