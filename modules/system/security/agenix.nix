# Agenix settings: age identity used to decrypt .age secrets via Home Manager,
# plus the per-host password hashes consumed by sysusers.
{ config, lib, inputs, ... }:

let
  cfg = config.systemSettings.agenix;
  user = config.systemSettings.users.name;

  # Password secrets are named per host (and per user), so no host name is
  # hardcoded here. Override the two name options if a host uses different names.
  passwordSecret = name: {
    file = ../../../secrets + "/${name}.age";
    owner = "root";
    group = "root";
    mode = "0400";
  };
in
{
  options.systemSettings.agenix = {
    enable = lib.mkEnableOption "agenix (decrypt .age secrets via HM at login)";

    identityPath = lib.mkOption {
      type = lib.types.str;
      default = "/home/${user}/.config/agenix/identity.txt";
      description = ''
        age identity file used to decrypt .age files.
        The matching public key must be a recipient in agenix-rules.nix (repo root).
      '';
      example = "/home/user/.config/agenix/identity.txt";
    };

    rootPasswordSecretName = lib.mkOption {
      type = lib.types.str;
      default = "${config.networking.hostName}-root-password";
      description = ''
        Name (without the `.age` suffix) of the secret holding the root password
        hash. Defaults to `<host>-root-password`; the file is read from
        `secrets/<name>.age`.
      '';
    };

    userPasswordSecretName = lib.mkOption {
      type = lib.types.str;
      default = "${config.networking.hostName}-${user}-password";
      description = ''
        Name (without the `.age` suffix) of the secret holding the user's
        password hash. Defaults to `<host>-<user>-password`.
      '';
    };
  };

  # Imports cannot be conditional, the NixOS module only activates via age.* below.
  imports = [ inputs.agenix.nixosModules.default ];

  config = lib.mkIf cfg.enable {
    environment.variables.AGE_PQC_REQUIRED = "YES";
    systemd.managerEnvironment.AGE_PQC_REQUIRED = "YES";
    systemd.user.settings.Manager.Environment = [ "AGE_PQC_REQUIRED=YES" ];

    home-manager.users.${user}.age.identityPaths = lib.mkForce [ cfg.identityPath ];

    age = {
      identityPaths = [ cfg.identityPath ];
      secrets = {
        ${cfg.rootPasswordSecretName} = passwordSecret cfg.rootPasswordSecretName;
        ${cfg.userPasswordSecretName} = passwordSecret cfg.userPasswordSecretName;
      };
    };

    # Durable passwords: /etc/shadow lives on the wiped root subvolume, so a
    # hashedPasswordFile from an agenix-decrypted secret is required.
    users.users.root.hashedPasswordFile = config.age.secrets.${cfg.rootPasswordSecretName}.path;
    users.users.${user}.hashedPasswordFile = config.age.secrets.${cfg.userPasswordSecretName}.path;
  };
}
