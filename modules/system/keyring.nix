# System-level gnome-keyring: D-Bus activation + PAM unlock on login.
{ config, pkgs, lib, ... }:

let
  cfg = config.systemSettings.keyring;
in
{
  options.systemSettings.keyring.enable = lib.mkEnableOption "gnome-keyring (system)";

  config = lib.mkIf cfg.enable {
    services.gnome.gnome-keyring.enable = true;

    # ssh-agent is handled by systemSettings.ssh.client (programs.ssh.startAgent)
    # when enabled; keep gcr-ssh-agent disabled to avoid conflicts.
    services.gnome.gcr-ssh-agent.enable = false;
  };
}
