# Noctalia v5 desktop shell.
{ config, pkgs, lib, ... }:

let
  cfg = config.userSettings.programs.noctalia;
in
{
  options.userSettings.programs.noctalia = {
    enable = lib.mkEnableOption "Noctalia v5 desktop shell";

    plugins = {
      colorPicker.enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Color picker plugin.";
      };
      protonVpn.enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "NoctaProton VPN plugin (controls Proton VPN from the bar).";
      };
      ideapadConservation.enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "IdeaPad Conservation Mode plugin (control Lenovo battery conservation mode from the Control Center).";
      };
      caffeinatePlus = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Caffeinate Plus plugin (timed caffeine sessions with a bar countdown).";
        };
        scrollStepMinutes = lib.mkOption {
          type = lib.types.ints.between 1 120;
          default = 15;
          description = "Minutes added/removed per scroll step on the Caffeinate Plus bar widget.";
        };
      };
      regionRecorder.enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Region screen recorder plugin.";
      };
      ocr.enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "OCR plugin (grab text from the screen).";
      };
    };
  };

  imports = [
    ./bar.nix
    ./control-center.nix
    ./desktop-widgets.nix
    ./idle.nix
    ./lockscreen.nix
    ./session.nix
    ./shell.nix
    ./wallpaper.nix
    ./widgets.nix
  ];

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      programs.noctalia = {
        enable = true;
        systemd.enable = true;

      settings = {
        accessibility = {
          ui_scale = 1.15;
        };

        audio = {
          enable_sounds = true;
          sound_volume = 1.0;
        };

        location = {
          auto_locate = true;
        };

        notification = {
          background_opacity = 0.75;
          history_retention_hours = 48;
        };

        osd = {
          background_opacity = 0.75;
          scale = 1.1;

          # No OSD popups for the media player or the input layout switch.
          kinds = {
            media = false;
            keyboard_layout = false;
          };
        };

        plugins = {
          enabled =
            lib.optionals cfg.plugins.colorPicker.enable [ "oldirtty/color_picker" ]
            ++ lib.optionals cfg.plugins.protonVpn.enable [ "riversyx/noctaproton-vpn" ]
            ++ lib.optionals cfg.plugins.ideapadConservation.enable [ "lux/ideapad-conservation-mode" ]
            ++ lib.optionals cfg.plugins.caffeinatePlus.enable [ "jonfriesen/caffeinate-plus" ]
            ++ lib.optionals cfg.plugins.regionRecorder.enable [ "h-jangra/region-recorder" ]
            ++ lib.optionals cfg.plugins.ocr.enable [ "fel/ocr" ];

          # An explicit list replaces the built-in sources, so re-add them.
          source = [
            {
              name = "official";
              kind = "git";
              location = "https://github.com/noctalia-dev/official-plugins";
              enabled = true;
            }
            {
              name = "community";
              kind = "git";
              location = "https://github.com/noctalia-dev/community-plugins";
              enabled = true;
            }
          ];
        };

        # Plugin settings (base layer; GUI edits in settings.toml win).
        plugin_settings = {
          "fel/ocr" = {
            languages = "por+eng";
          };
          "jonfriesen/caffeinate-plus" = {
            scroll_step_minutes = cfg.plugins.caffeinatePlus.scrollStepMinutes;
          };
        };

        theme = {
          templates = {
            builtin_ids = [ ];
            community_ids = [ ];
          };
        };
      };
    };
  }

    # Use per-tool modules so they keep their config and share a single store path.
    (lib.mkIf cfg.plugins.colorPicker.enable {
      userSettings.programs.hyprpicker.enable = lib.mkDefault true;
    })
    (lib.mkIf cfg.plugins.regionRecorder.enable {
      userSettings.programs.slurp.enable = lib.mkDefault true;
      userSettings.programs.ffmpeg.enable = lib.mkDefault true;
      userSettings.programs.wl-screenrec.enable = lib.mkDefault true;
    })
    (lib.mkIf cfg.plugins.ocr.enable {
      userSettings.programs.grim.enable = lib.mkDefault true;
      userSettings.programs.slurp.enable = lib.mkDefault true;
      userSettings.programs.tesseract.enable = lib.mkDefault true;
    })
  ]);
}
