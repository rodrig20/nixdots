# Stylix user theming from a fixed base16 scheme (shared, see lib/nix/stylix-theme.nix).
{ config, pkgs, lib, inputs, ... }:

let
  cfg = config.userSettings.stylix;
  theme = import ../../../lib/nix/stylix-theme.nix;
in
{
  options.userSettings.stylix.enable = lib.mkEnableOption "Stylix theming (fixed palette)";

  config = lib.mkIf cfg.enable {
    dconf.enable = true;
    dconf.settings."org/gnome/desktop/interface" = {
      accent-color = theme.accentColor;
    };

    stylix = {
      enable = true;

      autoEnable = true;

      base16Scheme = theme.scheme;

      polarity = theme.polarity;

      fonts = theme.fonts pkgs;

      cursor = {
        name = "Bibata-Modern-Classic";
        package = pkgs.bibata-cursors;
        size = 30;
      };

      targets.noctalia = {
        opacity.enable = false;
        image.enable = false;
      };

      targets.zen-browser = {
        enable = true;
        profileNames = [ "default" ];
      };
    };

    # Stylix owns the cursor theme/size, hyprcursor format is still ours.
    home.pointerCursor.hyprcursor = {
      enable = true;
      size = 30;
    };
  };
}
