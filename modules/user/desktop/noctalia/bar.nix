{ config, pkgs, lib, ... }:

let
  pg = config.userSettings.programs.noctalia.plugins;
in
lib.mkIf config.userSettings.programs.noctalia.enable (lib.mkMerge [
  {
    programs.noctalia.settings = {
      bar = {
        default = {
          background_opacity = 0.75;

          end = [
            "media"
            "group:g3"
            "group:g7"
            "group:g4"
            "group:g5"
            "group:g6"
          ];

          margin_ends = 50;
          scale = 1.5;

          start = [
            "group:g1"
            "group:g2"
            "tray"
          ];

          thickness = 36;

          capsule_group = [
            {
              accordion = false;
              enabled = true;
              fill = "surface_container";
              id = "g6";
              members = [
                "battery"
                "control-center"
              ];
              opacity = 1.0;
              padding = 6.0;
            }

            {
              accordion = false;
              enabled = true;
              fill = "surface_container";
              id = "g5";
              members = [
                "network"
                "bluetooth"
              ];
              opacity = 1.0;
              padding = 6.0;
            }

            {
              accordion = false;
              enabled = true;
              fill = "surface_container";
              id = "g4";
              members = [
                "brightness"
                "output_volume"
                "input_volume"
              ];
              opacity = 1.0;
              padding = 6.0;
            }

            {
              accordion = true;
              accordion_direction = "start";
              enabled = true;
              fill = "surface_container";
              id = "g3";
              members = lib.optionals (!pg.caffeinatePlus.enable) [ "caffeine" ]
                ++ lib.optionals pg.caffeinatePlus.enable [ "caffeinate-plus" ]
                ++ [
                  "clipboard"
                ]
                ++ lib.optional pg.protonVpn.enable "protonvpn";
              opacity = 1.0;
              padding = 6.0;
            }

            {
              accordion = true;
              accordion_direction = "start";
              enabled = true;
              fill = "surface_container";
              id = "g7";
              members = [
                "screenshot"
              ]
              ++ lib.optional pg.colorPicker.enable "color_picker"
              ++ lib.optional pg.regionRecorder.enable "recorder"
              ++ lib.optional pg.ocr.enable "ocr";
              opacity = 1.0;
              padding = 6.0;
            }

            {
              accordion = false;
              enabled = true;
              fill = "surface_container";
              id = "g2";
              members = [
                "sysmon"
                "power_profile"
              ];
              opacity = 1.0;
              padding = 6.0;
            }

            {
              accordion = false;
              enabled = true;
              fill = "surface_container";
              id = "g1";
              members = [
                "launcher"
                "workspaces"
              ];
              opacity = 1.0;
              padding = 6.0;
            }
          ];
        };
      };
    };
  }

  # NoctaProton VPN: shield widget in the utility group.
  (lib.mkIf pg.protonVpn.enable {
    programs.noctalia.settings.widget.protonvpn = {
      type = "riversyx/noctaproton-vpn:bar";
    };
  })

  # Caffeinate Plus: replaces the built-in caffeine icon with a timed countdown.
  (lib.mkIf pg.caffeinatePlus.enable {
    programs.noctalia.settings.widget."caffeinate-plus" = {
      type = "jonfriesen/caffeinate-plus:caffeine";
      scroll_repeat = "steps";

      actions = {
        scroll_up = "plugin jonfriesen/caffeinate-plus:service all add -${toString pg.caffeinatePlus.scrollStepMinutes}";
        scroll_down = "plugin jonfriesen/caffeinate-plus:service all add ${toString pg.caffeinatePlus.scrollStepMinutes}";
      };
    };
  })

  # Overrides the plugin's own clicks (only when the plugin is on).
  (lib.mkIf pg.colorPicker.enable {
    programs.noctalia.settings.widget.color_picker = {
      type = "oldirtty/color_picker:widget";

      actions = {
        left = "exec noctalia msg plugin oldirtty/color_picker:service all pick";
        right = "exec noctalia msg panel-toggle oldirtty/color_picker:panel";
      };
    };
  })

  # Region recorder: left = region select/record toggle, right = fullscreen/stop.
  (lib.mkIf pg.regionRecorder.enable {
    programs.noctalia.settings.widget.recorder = {
      type = "h-jangra/region-recorder:widget";
    };
  })

  # OCR: left = OCR selected region, right = OCR focused output.
  (lib.mkIf pg.ocr.enable {
    programs.noctalia.settings.widget.ocr = {
      type = "fel/ocr:ocr";
    };
  })
])
