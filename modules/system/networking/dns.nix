# Declarative DNS via systemd-resolved, with the provider chosen per host.
#
# systemd-resolved becomes the system stub resolver (/etc/resolv.conf ->
# 127.0.0.53), NetworkManager is told to hand link DNS to it, and resolvconf is
# disabled automatically by nixpkgs. No state needs to be persisted for
# impermanence.
#
# Providers with a known DoT hostname are configured as `IP#hostname` so
# DNSOverTLS=opportunistic validates the certificate (systemd-resolved syntax).
# Link-specific DNS (VPN, DHCP) still takes precedence over these global
# servers, which keeps split-DNS working with Proton VPN.
{ config, lib, ... }:

let
  cfg = config.systemSettings.networking.dns;

  providers = {
    cloudflare = {
      ipv4 = [ "1.1.1.1" "1.0.0.1" ];
      ipv6 = [ "2606:4700:4700::1111" "2606:4700:4700::1001" ];
      hostname = "cloudflare-dns.com";
    };
    quad9 = {
      ipv4 = [ "9.9.9.9" "149.112.112.112" ];
      ipv6 = [ "2620:fe::fe" "2620:fe::9" ];
      hostname = "dns.quad9.net";
    };
    adguard = {
      ipv4 = [ "94.140.14.14" "94.140.15.15" ];
      ipv6 = [ "2a10:50c0::ad1:ff" "2a10:50c0::ad2:ff" ];
      hostname = "dns.adguard-dns.com";
    };
    nextdns = {
      ipv4 = [ "45.90.28.0" "45.90.30.0" ];
      ipv6 = [ ];
    };
  };

  provider = providers.${cfg.provider} or null;

  providerServers =
    if cfg.provider == "system" then
      [ ]
    else if cfg.provider == "nextdns" then
      map (ip: "${ip}#${cfg.nextdnsProfile}@dns.nextdns.io") provider.ipv4
    else
      let
        ips = provider.ipv4 ++ provider.ipv6;
      in
        if cfg.dnsOverTls == "off" then ips
        else map (ip: "${ip}#${provider.hostname}") ips;

  servers = if cfg.servers != [ ] then cfg.servers else providerServers;
in
{
  options.systemSettings.networking.dns = {
    enable = lib.mkEnableOption "declarative DNS (systemd-resolved)";

    provider = lib.mkOption {
      type = lib.types.enum [
        "cloudflare"
        "quad9"
        "adguard"
        "nextdns"
        "system"
        "custom"
      ];
      default = "quad9";
      description = ''
        Recursive DNS provider. `system` uses only DNS given by NetworkManager
        (DHCP/VPN) with no global servers; `custom` requires `servers`.
      '';
    };

    servers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "1.1.1.1#cloudflare-dns.com" "9.9.9.9" ];
      description = ''
        Override the provider's DNS servers. Entries accept systemd-resolved's
        `IP#hostname` DoT syntax as well as plain IPs.
      '';
    };

    fallbackServers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "9.9.9.9#dns.quad9.net" ];
      description = ''
        FallbackDNS servers. Empty disables systemd-resolved's built-in
        fallback (Google), so traffic never leaks to an unchosen provider.
      '';
    };

    nextdnsProfile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "abcdef";
      description = "NextDNS profile ID; required when provider = \"nextdns\".";
    };

    dnsOverTls = lib.mkOption {
      type = lib.types.enum [ "off" "opportunistic" "yes" ];
      default = "opportunistic";
      description = ''
        DNSOverTLS mode. `opportunistic` uses TLS for servers that support it
        (including `IP#hostname` entries) while keeping plain DNS working for
        local/VPN resolvers. `yes` requires TLS on every query.
      '';
    };

    dnssec = lib.mkOption {
      type = lib.types.enum [ "no" "allow-downgrade" "yes" ];
      default = "allow-downgrade";
      description = "DNSSEC validation mode.";
    };

    searchDomains = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "lan" ];
      description = "Search domains for unqualified hostnames (Domains).";
    };

    llmnr = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Link-Local Multicast Name Resolution.";
    };

    multicastDns = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "mDNS via systemd-resolved (for local .local names).";
    };

    cache = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable systemd-resolved's in-memory DNS cache.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.provider != "nextdns" || cfg.nextdnsProfile != null;
        message = "systemSettings.networking.dns.nextdnsProfile is required when provider = \"nextdns\"";
      }
      {
        assertion = cfg.provider != "custom" || cfg.servers != [ ];
        message = "systemSettings.networking.dns.servers is required when provider = \"custom\"";
      }
    ];

    services.resolved = {
      enable = true;
      settings.Resolve = {
        DNS = servers;
        FallbackDNS = cfg.fallbackServers;
        Domains = cfg.searchDomains;
        DNSOverTLS = cfg.dnsOverTls;
        DNSSEC = cfg.dnssec;
        LLMNR = if cfg.llmnr then "yes" else "no";
        MulticastDNS = if cfg.multicastDns then "yes" else "no";
        Cache = if cfg.cache then "yes" else "no";
      };
    };
  };
}
