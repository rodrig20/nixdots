# UEFI Secure Boot via Lanzaboote (requires systemSettings.boot.enable).
#
# One-time setup (keys are NOT created by Nix; they must exist before switch):
#   1. BIOS -> Secure Boot -> Clear keys / Setup Mode
#   2. sudo sbctl create-keys
#   3. sudo nixos-rebuild switch --flake /home/rodri/nixdots#<host>
#   4. sudo sbctl enroll-keys --microsoft
#   5. sbctl verify
#   6. BIOS -> Secure Boot -> Enabled (User mode)
#
# Backup /var/lib/sbctl somewhere safe. Recovery if it breaks:
# BIOS -> Secure Boot -> Disabled.
#
# Measured boot (optional, requires TPM2 + LUKS): enable
# `systemSettings.boot.secureboot.measuredBoot.enable`. After the first boot
# with Secure Boot active, enroll the TPM2 LUKS key against the pcrlock policy:
#   sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto \
#     --tpm2-pcrlock=/var/lib/systemd/pcrlock.json /dev/disk/by-partlabel/root
# (add --tpm2-with-pin=true on attended machines.)
{ config, lib, pkgs, inputs, ... }:

let
  cfg = config.systemSettings.boot.secureboot;
  mb = cfg.measuredBoot;
in
{
  options.systemSettings.boot.secureboot = {
    enable = lib.mkEnableOption "UEFI Secure Boot via Lanzaboote";

    measuredBoot = {
      enable = lib.mkEnableOption "measured boot via Lanzaboote + systemd-pcrlock (requires TPM2/LUKS and Secure Boot)";

      pcrs = lib.mkOption {
        type = lib.types.listOf (lib.types.enum [ 0 1 2 3 4 7 ]);
        default = [ 0 4 7 ];
        description = "PCRs to lock via systemd-pcrlock (see Lanzaboote measured-boot docs).";
      };
    };
  };

  # Imports cannot be conditional, so the module is always imported;
  # it only activates when boot.lanzaboote.enable is set below.
  imports = [ inputs.lanzaboote.nixosModules.lanzaboote ];

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !mb.enable || config.systemSettings.disko.luks.tpm2;
        message = "systemSettings.boot.secureboot.measuredBoot.enable requires systemSettings.disko.luks.tpm2 (and luks.enable)";
      }
    ];

    # Lanzaboote replaces systemd-boot.
    boot.loader.systemd-boot.enable = lib.mkForce false;
    # systemd-pcrlock currently supports at most 4 generation variants.
    boot.loader.systemd-boot.configurationLimit = lib.mkIf mb.enable (lib.mkForce 4);

    boot.lanzaboote = {
      enable = true;
      # Where `sbctl create-keys` put the PK/KEK/db keys (default location).
      pkiBundle = "/var/lib/sbctl";
      measuredBoot = {
        enable = mb.enable;
        pcrs = mb.pcrs;
      };
    };

    # Impermanence: without the Secure Boot keys the machine won't boot back
    # into user mode after a reboot (see the backup note at the top). Measured
    # boot also needs its pcrlock policy/measurements to survive reboots.
    # Note: libvirt already persists /var/lib/systemd as a whole directory, so
    # persisting pcrlock.json as a separate file would conflict on that case.
    environment.persistence.${config.systemSettings.impermanence.persistentStoragePath} =
      lib.mkIf config.systemSettings.impermanence.enable {
        directories =
          [ "/var/lib/sbctl" ]
          ++ lib.optionals mb.enable [ "/var/lib/pcrlock.d" ];
        files =
          lib.optionals (mb.enable && !config.systemSettings.virtualisation.libvirt.enable)
            [ "/var/lib/systemd/pcrlock.json" ];
      };

    environment.systemPackages = [ pkgs.sbctl ];
  };
}
