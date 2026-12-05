{ config, lib, pkgs, ... }:

let
  cfg = config.profiles.etherpad;
in
{
  options.profiles.etherpad = {
    enable = lib.mkEnableOption "Enable the Etherpad profile";

    fqdn = lib.mkOption {
      type = lib.types.str;
      description = ''
        The FQDN for the nginx vHost of Etherpad.
      '';
    };

    aliasDomains = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = ''
        List of alternative Domains for the nginx vHost of Etherpad.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    networking.firewall.allowedTCPPorts = [ 80 443 ];

    sops.secrets = {
      "tls-cert" = {
        owner = "nginx";
        group = "nginx";
        mode = "0400";
      };
      "tls-cert-key" = {
        owner = "nginx";
        group = "nginx";
        mode = "0400";
      };
    };

    systemd.services.etherpad = {
      enable = true;
      description = "Etherpad Lite, the collaborative editor.";
      serviceConfig = {
        Type = "simple";
        WorkingDirectory = "/var/lib/etherpad-lite";
        ExecStart = "${pkgs.pnpm_12}/bin/pnpm run prod";
        Restart = "always";
        User = "etherpad";
        Group = "etherpad";
        Environment = [
          "NODE_ENV=production"
          "PATH=${pkgs.nodejs_24}/bin:${pkgs.pnpm_12}/bin:/run/current-system/sw/bin"
        ];
      };
      after = [ "syslog.target" "network.target" ];
      wantedBy = [ "multi-user.target" ];
    };

    services = {
      nginx = {
        enable = true;
        virtualHosts."${cfg.fqdn}" = {
          serverAliases = cfg.aliasDomains;
          forceSSL = true;
          sslCertificate = config.sops.secrets."tls-cert".path;
          sslCertificateKey = config.sops.secrets."tls-cert-key".path;
          locations."/" = {
            proxyPass = "http://localhost:9001";
            proxyWebsockets = true;
            extraConfig = ''
              allow 10.170.20.105;
              deny all;
            '';
          };
        };
      };
    };

    users.users.etherpad = {
      isNormalUser = true;
      home = "/var/lib/etherpad-lite";
    };

    users.groups.etherpad.members = [ "etherpad" ];

    environment.systemPackages = [
      pkgs.git
      pkgs.nodejs_24
      pkgs.pnpm_12
    ];
  };
}