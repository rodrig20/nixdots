# OpenSSH/SSH: optional client and/or server roles with hardened defaults.
{ config, lib, ... }:

let
  cfg = config.systemSettings.ssh;
  user = config.systemSettings.users.name;
in
{
  options.systemSettings.ssh = {
    client = {
      enable = lib.mkEnableOption "SSH client (outbound SSH access to other hosts)";

      startAgent = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Start ssh-agent for the user session.";
      };
    };

    server = {
      enable = lib.mkEnableOption "OpenSSH server (inbound SSH access to this host)";

      openFirewall = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Open the SSH port in the firewall.";
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 22;
        description = "TCP port for the SSH server.";
      };

      passwordAuthentication = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Allow password authentication (prefer SSH keys).";
      };

      permitRootLogin = lib.mkOption {
        type = lib.types.enum [ "yes" "without-password" "prohibit-password" "forced-commands-only" "no" ];
        default = "no";
        description = "Whether root can log in over SSH.";
      };

      allowUsers = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ user ];
        description = "Users allowed to log in via SSH. Empty list disables the AllowUsers restriction.";
      };

      fail2ban.enable = lib.mkEnableOption "fail2ban protection for the SSH server";

      extraSettings = lib.mkOption {
        type = lib.types.attrs;
        default = { };
        description = "Extra settings merged into services.openssh.settings.";
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.client.enable {
      programs.ssh = {
        startAgent = cfg.client.startAgent;

        # Conservative client defaults (per-user ~/.ssh/config can override).
        extraConfig = ''
          Host *
            HashKnownHosts yes
            ServerAliveInterval 60
            ServerAliveCountMax 3
        '';
      };
    })

    (lib.mkIf cfg.server.enable {
      services.openssh = {
        enable = true;
        openFirewall = cfg.server.openFirewall;
        ports = [ cfg.server.port ];
        settings = lib.mkMerge [
          {
            PasswordAuthentication = cfg.server.passwordAuthentication;
            KbdInteractiveAuthentication = false;
            PermitRootLogin = cfg.server.permitRootLogin;
            X11Forwarding = false;
            PermitEmptyPasswords = false;
            MaxAuthTries = 3;
            ClientAliveInterval = 300;
            ClientAliveCountMax = 2;
          }
          (lib.mkIf (cfg.server.allowUsers != [ ]) {
            AllowUsers = cfg.server.allowUsers;
          })
          cfg.server.extraSettings
        ];
      };

      services.fail2ban = lib.mkIf cfg.server.fail2ban.enable {
        enable = true;
        maxretry = 5;
        bantime = "10m";
        bantime-increment = {
          enable = true;
          maxtime = "24h";
          factor = "4";
        };
        jails.sshd.settings = {
          enabled = true;
          port = toString cfg.server.port;
          mode = "aggressive";
        };
      };

      # Host keys are persisted by modules/system/networking/networking.nix when
      # services.openssh.enable is true and impermanence is enabled.
    })
  ];
}
