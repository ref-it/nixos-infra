{ config, lib, pkgs, ... }:

let
  cfg = config.profiles.vaultwarden;
in
{
  options.profiles.vaultwarden = {
    enable = lib.mkEnableOption "Enable the Vaultwarden profile";

    fqdn = lib.mkOption {
      type = lib.types.str;
      description = ''
        The FQDN for the nginx vHost of Vaultwarden.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    networking.firewall.allowedTCPPorts = [ 80 443 ];

    sops.secrets = {
      # Env file for the service, kept as one multi-line value in secrets.yaml.
      "vaultwarden-env" = {
        owner = "root";
        group = "root";
        mode = "0400";
        restartUnits = [ "vaultwarden.service" ];
      };
      "borg-passphrase" = {
        owner = "root";
        group = "root";
        mode = "0400";
      };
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

    services.postgresql = {
      enable = true;
      ensureDatabases = [ "vaultwarden" ];
      ensureUsers = [
        {
          name = "vaultwarden";
          ensureDBOwnership = true;
        }
      ];
    };

    services.vaultwarden = {
      enable = true;
      package = pkgs.vaultwarden-postgresql;
      dbBackend = "postgresql";
      config = {
        DOMAIN = "https://${cfg.fqdn}";
        SIGNUPS_ALLOWED = false;
        EMERGENCY_ACCESS_ALLOWED = false;
        EMAIL_CHANGE_ALLOWED = false;
        PASSWORD_HINTS_ALLOWED = false;
        SMTP_HOST = "imap.fem.tu-ilmenau.de";
        SMTP_PORT = 587;
        SMTP_SECURITY = "starttls";
        SMTP_FROM = "vaultwarden@stura-ilmenau.de";
        SMTP_FROM_NAME = "Vaultwarden | Studierendenrat Ilmenau";
        DATABASE_URL = "postgresql:///vaultwarden?host=/run/postgresql";
        ROCKET_ADDRESS = "::1";
        ROCKET_PORT = 8222;
        SSO_ENABLED = true;
        SSO_AUTHORITY = "https://auth.stura-ilmenau.de/realms/stura";
      };
      environmentFile = config.sops.secrets."vaultwarden-env".path;
    };

    services.nginx = {
      enable = true;
      recommendedProxySettings = true;
      recommendedTlsSettings = true;
      virtualHosts."${cfg.fqdn}" = {
        forceSSL = true;
        sslCertificate = config.sops.secrets."tls-cert".path;
        sslCertificateKey = config.sops.secrets."tls-cert-key".path;
        locations."/" = {
          proxyPass = "http://localhost:8222";
          extraConfig = ''
            allow 10.170.20.105;
            deny all;
          '';
          proxyWebsockets = true;
        };
      };
    };

    services.postgresqlBackup = {
      enable = true;
      startAt = "*-*-* 03:05:00";
      databases = [ "vaultwarden" ];
    };

    services.borgbackup.jobs.vaultwarden = {
      user = "root";
      group = "root";
      repo = "ssh://backup:23/./vaultwarden";
      paths = [ "/var/lib/bitwarden_rs" "/var/backup/postgresql/vaultwarden.sql.gz" ];
      doInit = false;
      startAt = [ "*-*-* 03:30:00" ];
      encryption.mode = "repokey";
      encryption.passCommand = "cat ${config.sops.secrets."borg-passphrase".path}";
      prune.keep.within = "1y";
      compression = "auto,zstd";
      dateFormat = "+%Y-%m-%d";
      archiveBaseName = "backup";
    };
  };
}
