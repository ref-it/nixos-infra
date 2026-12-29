{ config, lib, ... }:


let
  cfg = config.profiles.calendar;
in
{
  options.profiles.calendar = {
    enable = lib.mkEnableOption "the group calendar (ref-it/calendar)";

    fqdn = lib.mkOption {
      type = lib.types.str;
      description = "Public FQDN of the calendar.";
    };

    trustedProxies = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "10.170.20.105" ];
      description = ''
        Reverse proxies allowed to connect, and whose X-Forwarded-* headers
        are trusted (client IP for rate limits, HTTPS detection).
      '';
    };

    oidc = {
      issuer = lib.mkOption {
        type = lib.types.str;
        default = "https://irma.stura-ilmenau.de/stura";
        description = "OIDC issuer; /.well-known/openid-configuration is appended.";
      };
      allowedGroups = lib.mkOption {
        type = lib.types.nonEmptyListOf lib.types.str;
        description = ''
          Groups allowed into the admin backend. Upstream lets every account
          of the IdP in when this is empty, hence non-empty here.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable {
    networking.firewall.extraInputRules = lib.concatMapStrings (ip: ''
      ip saddr ${ip} tcp dport 80 accept
    '') cfg.trustedProxies;

    sops.secrets."calendar-oidc-client-secret" = {
      owner = "root";
      group = "root";
      mode = "0400";
      restartUnits = [ "calendar-setup.service" ];
    };
    sops.secrets."calendar-oidc-client-id" = {
      owner = "root";
      group = "root";
      mode = "0400";
    };
    sops.secrets."calendar-mail-password" = {
      owner = "root";
      group = "root";
      mode = "0400";
    };
    # Appended to the .env. clientId must stay null: the first occurrence of
    # a key wins.
    sops.templates."calendar-env" = {
      owner = "root";
      group = "root";
      mode = "0400";
      content = ''
        OIDC_CLIENT_ID="${config.sops.placeholder."calendar-oidc-client-id"}"
        MAIL_PASSWORD='${config.sops.placeholder."calendar-mail-password"}'
      '';
      restartUnits = [ "calendar-setup.service" ];
    };
    sops.secrets."borg-passphrase" = {
      owner = "root";
      group = "root";
      mode = "0400";
    };

    services.postgresqlBackup = {
      enable = true;
      startAt = "*-*-* 03:20:00";
      databases = [ config.services.calendar.database.name ];
    };

    services.borgbackup.jobs.calendar = {
      user = "root";
      group = "root";
      repo = "ssh://backup:23/./calendar";
      paths = [
        config.services.calendar.dataDir
        "${config.services.postgresqlBackup.location}/${config.services.calendar.database.name}.sql.gz"
      ];
      exclude = [
        "${config.services.calendar.dataDir}/cache"
        "${config.services.calendar.dataDir}/storage/framework"
      ];
      doInit = false;
      startAt = [ "*-*-* 03:50:00" ];
      encryption.mode = "repokey";
      encryption.passCommand = "cat ${config.sops.secrets."borg-passphrase".path}";
      prune.keep.within = "1y";
      compression = "auto,zstd";
      dateFormat = "+%Y-%m-%d";
      archiveBaseName = "backup";
    };

    services.calendar = {
      enable = true;
      hostName = cfg.fqdn;
      oidc = {
        baseUrl = cfg.oidc.issuer;
        clientId = null;
        inherit (cfg.oidc) allowedGroups;
        clientSecretFile = config.sops.secrets."calendar-oidc-client-secret".path;
      };
      environmentFile = config.sops.templates."calendar-env".path;
      monitors = {
        maxUploadSize = 100;
        websocket = {
          enable = true;
          # Caps the total: every connection comes from the reverse proxy,
          # which sets the per-client limit.
          connectionsPerAddress = 500;
        };
      };
      publicFiles = lib.genAttrs [
        "logo.svg"
        "logo-small.svg"
        "favicon.svg"
        "favicon.png"
        "apple-touch-icon.png"
      ] (name: ./public + "/${name}");
      settings = {
        APP_NAME = "Studentischer Veranstaltungskalender";
        APP_TIMEZONE = "Europe/Berlin";
        APP_LOCALE = "de";
        LOG_LEVEL = "warning";
        MAIL_MAILER = "smtp";
        MAIL_HOST = "imap.fem.tu-ilmenau.de";
        MAIL_PORT = 587;
        MAIL_USERNAME = "calendar@stura-ilmenau.de";
        MAIL_FROM_ADDRESS = "calendar@stura-ilmenau.de";
        MAIL_FROM_NAME = "Studentischer Veranstaltungskalender";
        NEWSLETTER_ENABLED = true;
        NEWSLETTER_SIGNUP = false;
        NEWSLETTER_ORGANIZATION = "Studierendenrat der TU Ilmenau";
        NEWSLETTER_WEBSITE = "https://www.stura-ilmenau.de/";
        TRUSTED_PROXIES = cfg.trustedProxies;
        CALENDAR_SYNC_PAST_DAYS = 30;
        CALENDAR_SYNC_FUTURE_DAYS = 90;
        # Our IdP only sends the groups claim if the scope is requested.
        OIDC_SCOPES = [ "openid" "email" "profile" "groups" ];
      };
      nginx.extraConfig = ''
        ${lib.concatMapStrings (ip: "allow ${ip};\n") cfg.trustedProxies}
        deny all;
        fastcgi_hide_header X-Powered-By;
      '';
    };
  };
}
