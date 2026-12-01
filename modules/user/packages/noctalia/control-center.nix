{ config, pkgs, lib, ... }:

let
  conservationEnabled = config.userSettings.programs.noctalia.plugins.ideapadConservation.enable;
in
lib.mkIf config.userSettings.programs.noctalia.enable {
  programs.noctalia.settings.control_center = {
    width = 800;

    shortcuts = [
      {
        type = "wifi";
      }

      {
        type = "bluetooth";
      }

      {
        type = "audio";
      }

      {
        type = "mic_mute";
      }
    ]
    ++ lib.optionals (!conservationEnabled) [
      {
        type = "caffeine";
      }
    ]
    ++ lib.optionals conservationEnabled [
      {
        type = "lux/ideapad-conservation-mode:conservation-mode";
      }
    ]
    ++ [
      {
        type = "power_profile";
      }
    ];
  };
}
