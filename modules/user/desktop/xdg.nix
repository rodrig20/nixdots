# Default applications by MIME type and XDG user directories.
{ config, pkgs, lib, ... }:

let
  cfg = config.userSettings.xdg;
in
{
  options.userSettings.xdg.enable = lib.mkEnableOption "xdg default applications and user dirs";

  config = lib.mkIf cfg.enable {
    xdg.mimeApps = {
      enable = true;

      defaultApplications = {
        "text/plain" = [ "micro.desktop" ];
        "inode/directory" = [ "org.gnome.Nautilus.desktop" ];

        "x-scheme-handler/http" = [ "zen-twilight.desktop" ];
        "x-scheme-handler/https" = [ "zen-twilight.desktop" ];
        "x-scheme-handler/file" = [ "zen-twilight.desktop" ];

        "image/png" = [ "org.gnome.Loupe.desktop" ];
        "image/jpeg" = [ "org.gnome.Loupe.desktop" ];
        "image/gif" = [ "org.gnome.Loupe.desktop" ];
        "image/webp" = [ "org.gnome.Loupe.desktop" ];
        "image/svg+xml" = [ "org.gnome.Loupe.desktop" ];

        "video/mp4" = [ "mpv.desktop" ];
        "video/x-matroska" = [ "mpv.desktop" ];
        "video/webm" = [ "mpv.desktop" ];
        "video/x-msvideo" = [ "mpv.desktop" ];
        "video/quicktime" = [ "mpv.desktop" ];
        "video/mpeg" = [ "mpv.desktop" ];

        "audio/mpeg" = [ "mpv.desktop" ];
        "audio/flac" = [ "mpv.desktop" ];
        "audio/ogg" = [ "mpv.desktop" ];
        "audio/wav" = [ "mpv.desktop" ];
        "audio/opus" = [ "mpv.desktop" ];
      };
    };

    xdg.userDirs = {
      enable = true;
      createDirectories = true;
    };

    # mpv and Noctalia save screenshots here; guarantee it exists even before
    # the first screenshot or if the directory was removed manually.
    home.activation.ensureScreenshotsDir = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      $DRY_RUN_CMD mkdir -p "$HOME/Pictures/Screenshots"
    '';
  };
}
