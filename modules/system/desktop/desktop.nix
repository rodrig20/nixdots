# Desktop environment: Hyprland (Wayland compositor) + GDM + portals.
{ config, pkgs, lib, ... }:

let
  cfg = config.systemSettings.desktop;
in
{
  options.systemSettings.desktop = {
    enable = lib.mkEnableOption "desktop (Hyprland + GDM + portals)";

    thumbnails.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Thumbnail generation and quick previews for file managers (Nautilus).";
    };
  };

  config = lib.mkIf cfg.enable {
    services.displayManager = {
      gdm.enable = true;
      defaultSession = "hyprland";
    };

    # File manager trash support, MTP, etc.
    services.gvfs.enable = true;

    # Thumbnails/previews for Nautilus (and other file managers).
    services.tumbler.enable = cfg.thumbnails.enable;
    services.gnome.sushi.enable = cfg.thumbnails.enable;
    environment.systemPackages = lib.optionals cfg.thumbnails.enable [
      pkgs.ffmpegthumbnailer
    ];

    # Privilege escalation UI
    security.polkit.enable = true;
    # setuid pkexec wrapper for apps that shell out to pkexec (e.g. GParted).
    security.polkit.enablePkexecWrapper = true;

    environment.sessionVariables = {
      # Chromium/Electron Wayland support
      NIXOS_OZONE_WL = "1";
      # Input method for GTK apps
      GTK_IM_MODULE = "gtk-im-context-simple";
    };

    programs.hyprland = {
      enable = true;
      # X11 app compatibility
      xwayland.enable = true;
    };

    xdg.portal = {
      enable = true;
      # hyprland portal is added automatically by programs.hyprland.enable
      extraPortals = [
        pkgs.xdg-desktop-portal-gtk
      ];
      config.common = {
        default = [ "hyprland" ];
        "org.freedesktop.impl.portal.FileChooser" = [ "gtk" ];
      };
    };

    # Lets the Hyprland autostart hook start graphical-session.target (needed by xdg-desktop-portal.service).
    systemd.user.targets."graphical-session" = {
      description = "Current graphical user session";
      documentation = [ "man:systemd.special(7)" ];
      requires = [ "basic.target" ];
      unitConfig = {
        RefuseManualStart = "no";
        StopWhenUnneeded = "no";
      };
    };

    # Impermanence: colour profiles only matter when colord itself runs
    # (pulled in by e.g. GNOME/CUPS).
    environment.persistence.${config.systemSettings.impermanence.persistentStoragePath} =
      lib.mkIf config.systemSettings.impermanence.enable {
        directories = lib.optional config.services.colord.enable "/var/lib/colord";
      };
  };
}
