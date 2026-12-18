# Hardware abstraction with vendor-specific CPU/GPU config.
{ config, pkgs, lib, ... }:

let
  cfg = config.systemSettings.hardware;
in
{
  options.systemSettings.hardware = {
    enable = lib.mkEnableOption "hardware configuration";

    power = {
      powerProfilesDaemon.enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable power-profiles-daemon for power profile switching.";
      };

      upower.enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable UPower for battery/power reporting.";
      };

      lidSwitch = lib.mkOption {
        type = lib.types.enum [ "ignore" "poweroff" "reboot" "halt" "kexec" "suspend" "hibernate" "hybrid-sleep" "suspend-then-hibernate" "lock" ];
        default = "suspend-then-hibernate";
        description = "Logind action when the lid is closed on battery.";
      };

      lidSwitchDocked = lib.mkOption {
        type = lib.types.enum [ "ignore" "poweroff" "reboot" "halt" "kexec" "suspend" "hibernate" "hybrid-sleep" "suspend-then-hibernate" "lock" ];
        default = "suspend-then-hibernate";
        description = "Logind action when the lid is closed while docked.";
      };

      lidSwitchExternalPower = lib.mkOption {
        type = lib.types.enum [ "ignore" "poweroff" "reboot" "halt" "kexec" "suspend" "hibernate" "hybrid-sleep" "suspend-then-hibernate" "lock" ];
        default = "suspend-then-hibernate";
        description = "Logind action when the lid is closed on external power.";
      };

      suspendThenHibernateDelay = lib.mkOption {
        type = lib.types.str;
        default = "30min";
        description = "Delay before hibernation when using suspend-then-hibernate.";
      };

      zram = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Enable zram swap.";
        };

        memoryPercent = lib.mkOption {
          type = lib.types.ints.positive;
          default = 40;
          description = "Maximum zram size as a percentage of RAM.";
        };

        priority = lib.mkOption {
          type = lib.types.int;
          default = 100;
          description = "zram swap priority.";
        };
      };
    };
  };

  options.hardware.pc = lib.mkOption {
    type = lib.types.submodule {
      options = {
        cpuVendor = lib.mkOption {
          type = lib.types.enum [ "intel" "other" ];
          default = "other";
          description = "CPU vendor for hardware-specific config (intel, other)";
        };
        gpuVendor = lib.mkOption {
          type = lib.types.enum [ "igpu_intel" "other" ];
          default = "other";
          description = "GPU vendor for hardware-specific config (igpu_intel, other)";
        };
      };
    };
    description = "Hardware vendor knobs for this PC";
  };

  imports = [
    ./cpu/intel.nix
    ./gpu/igpu_intel.nix
  ];

  config = lib.mkIf cfg.enable {
    hardware.enableRedistributableFirmware = true;
    hardware.graphics.enable = true;
    hardware.graphics.enable32Bit = true;

    # Dynamic linker stub for non-Nix binaries
    programs.nix-ld = {
      enable = true;
      libraries = with pkgs; [
        stdenv.cc.cc.lib
        libGL
        libx11
        libxcursor
        libxi
        libxinerama
        libxrandr
        libxxf86vm
      ];
    };
    services.fwupd.enable = true;
    services.udisks2.enable = true;
    hardware.bluetooth = {
      enable = true;
      powerOnBoot = false;
    };

    # Impermanence: paired devices and adapter settings live here.
    environment.persistence.${config.systemSettings.impermanence.persistentStoragePath} =
      lib.mkIf config.systemSettings.impermanence.enable {
        directories = [ "/var/lib/bluetooth" ];
      };
    services.power-profiles-daemon.enable = cfg.power.powerProfilesDaemon.enable;
    services.upower.enable = cfg.power.upower.enable;

    # Physical power button / lid behavior (declarative per host).
    services.logind.settings.Login = {
      HandlePowerKey = "suspend";
      HandlePowerKeyLongPress = "poweroff";

      HandleLidSwitch = cfg.power.lidSwitch;
      HandleLidSwitchDocked = cfg.power.lidSwitchDocked;
      HandleLidSwitchExternalPower = cfg.power.lidSwitchExternalPower;
    };

    systemd.sleep.settings.Sleep.HibernateDelaySec = cfg.power.suspendThenHibernateDelay;

    services.fstrim.enable = true;
    services.smartd.enable = true;
    zramSwap = {
      enable = cfg.power.zram.enable;
      memoryPercent = cfg.power.zram.memoryPercent;
      priority = cfg.power.zram.priority;
    };
  };
}
