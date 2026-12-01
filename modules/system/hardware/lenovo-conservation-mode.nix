# Lenovo battery conservation mode: stops charging below 100%, with unprivileged
# control for the Noctalia IdeaPad Conservation Mode plugin.
{ config, pkgs, lib, ... }:

let
  cfg = config.systemSettings.hardware.conservation-mode;
  userName = config.systemSettings.users.name;
  noctaliaEnabled = config.home-manager.users.${userName}.userSettings.programs.noctalia.enable;
in
{
  options.systemSettings.hardware.conservation-mode.enable =
    lib.mkEnableOption "Lenovo battery conservation mode";

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      users.groups.lenovoctl.members = [ userName ];

      services.udev.extraRules = ''
        ACTION=="bind", SUBSYSTEM=="platform", DRIVER=="ideapad_acpi", RUN+="${pkgs.coreutils}/bin/chgrp lenovoctl /sys%p/conservation_mode", RUN+="${pkgs.coreutils}/bin/chmod 664 /sys%p/conservation_mode"
      '';
    }

    # With Noctalia active, the Control Center shortcut owns the state and the
    # firmware keeps the last choice across reboots. Do not force it back on.
    (lib.mkIf (!noctaliaEnabled) {
      systemd.services.lenovo-conservation-mode = {
        description = "Enable Lenovo battery conservation mode";
        wantedBy = [ "multi-user.target" ];
        after = [ "systemd-modules-load.service" ];
        serviceConfig.Type = "oneshot";
        script = ''
          echo 1 > /sys/bus/platform/drivers/ideapad_acpi/*/conservation_mode
        '';
      };
    })
  ]);
}
