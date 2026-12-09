# Hyprland compositor dotfiles.
{ config, pkgs, lib, ... }:

let
  cfg = config.userSettings.programs.hyprland;
  noctalia = config.userSettings.programs.noctalia;

  hyprdot = name: { content = ../../../config/hypr/${name}.lua; };

  cursor =
    if config.stylix.enable && config.stylix.cursor != null then
      config.stylix.cursor
    else
      null;
  cursorSize = if cursor != null then toString cursor.size else "24";
  cursorName = if cursor != null then cursor.name else "Bibata-Modern-Classic";
in
{
  options.userSettings.programs.hyprland.enable = lib.mkEnableOption "hyprland dotfiles";

  config = lib.mkIf cfg.enable {
    wayland.windowManager.hyprland = {
      enable = true;
      configType = "lua";
      package = pkgs.hyprland;
      systemd.enable = false;

      # Hyprland 0.56: no cursor.size option — size is env-only.
      settings.env = [
        { _args = [ "XCURSOR_SIZE" cursorSize ]; }
        { _args = [ "XCURSOR_THEME" cursorName ]; }
        { _args = [ "HYPRCURSOR_SIZE" cursorSize ]; }
        { _args = [ "HYPRCURSOR_THEME" cursorName ]; }
        { _args = [ "GDK_WAYLAND_DISABLE" "ext_background_effect_manager_v1" ]; }
      ];

      extraLuaFiles = {
        monitors = hyprdot "monitors";
        autostart = hyprdot "autostart";
        gestures = hyprdot "gestures";
        input = hyprdot "input";
        binds = hyprdot "binds";
        general = hyprdot "general";
        layouts = hyprdot "layouts";
        animations = hyprdot "animations";
      }
      # Noctalia shell: only when the shell is enabled, and plugin binds only when their plugin is enabled.
      // lib.optionalAttrs noctalia.enable {
        "noctalia.noctalia" = hyprdot "noctalia/noctalia";
        "noctalia.noctalia-binds" = hyprdot "noctalia/noctalia-binds";
      }
      // lib.optionalAttrs (noctalia.enable && noctalia.plugins.colorPicker.enable) {
        "noctalia.noctalia-plugins.color-picker" = hyprdot "noctalia/noctalia-plugins/color-picker";
      }
      // lib.optionalAttrs (noctalia.enable && noctalia.plugins.regionRecorder.enable) {
        "noctalia.noctalia-plugins.region-recorder" = hyprdot "noctalia/noctalia-plugins/region-recorder";
      }
      // lib.optionalAttrs (noctalia.enable && noctalia.plugins.ocr.enable) {
        "noctalia.noctalia-plugins.ocr" = hyprdot "noctalia/noctalia-plugins/ocr";
      };
    };

    # hyprland.lua is HM-generated as a store symlink; replace it with a writable copy
    # at activation so GUI tools can edit it at runtime. Rebuild/activation restores
    # the declarative HM-generated version.
    home.activation.resetHyprlandLua = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      target="$HOME/.config/hypr/hyprland.lua"
      if [ -e "$target" ] || [ -L "$target" ]; then
        $DRY_RUN_CMD cp --dereference --no-preserve=mode,ownership "$target" "$target.hm-tmp"
        $DRY_RUN_CMD chmod 644 "$target.hm-tmp"
        $DRY_RUN_CMD mv -f "$target.hm-tmp" "$target"
      fi
    '';

    # xhost for the session autostart grant (root GUI apps on XWayland).
    home.packages = [ pkgs.xhost ];
  };
}
