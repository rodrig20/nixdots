# Optional install helper exposed as a runnable app/script in the flake.
# It does NOT auto-run; it packages the repo's manual install flow into a
# single command with the required tools in PATH.
{ config, lib, pkgs, ... }:

let
  cfg = config.systemSettings.installTools;
in
{
  options.systemSettings.installTools.enable =
    lib.mkEnableOption "install helper tools (disko, sbctl, cryptsetup) in system PATH";

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      pkgs.disko
      pkgs.sbctl
      pkgs.cryptsetup
      pkgs.jq
      pkgs.gawk
    ];
  };
}
