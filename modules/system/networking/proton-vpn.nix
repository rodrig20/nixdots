# Proton VPN CLI: official `protonvpn` client used by the NoctaProton VPN plugin.
{ config, pkgs, lib, ... }:

let
  cfg = config.systemSettings.networking.protonVpn;
in
{
  options.systemSettings.networking.protonVpn.enable =
    lib.mkEnableOption "Proton VPN CLI (protonvpn)";

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ pkgs.proton-vpn-cli ];

  };
}
