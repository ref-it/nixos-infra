{ config, lib, ... }:

# Group calendar (https://github.com/ref-it/calendar), via the NixOS module of
# its flake (services.calendar). Events come from Nextcloud CalDAV calendars,
# one per group, set up in the admin backend (/admin, OIDC login only).
#
# Secrets: sops secrets "calendar-oidc-client-id" and
# "calendar-oidc-client-secret" (just the values).
# The APP_KEY is generated on first start in /var/lib/calendar/app-key; never
# delete it, it encrypts data.
#
# Manual sync: calendar-artisan calendar:sync [group]
#
# Monitors (/display/<token>, set up in the backend): slides with events,
# DWD weather, canteen menus, images/videos and NINA warnings. The scheduler
# fetches the data (monitors:weather, monitors:warnings, monitors:canteens).
# Changes reach the monitors via WebSocket (Laravel Reverb, service
# calendar-reverb, nginx forwards /app/ to it); its key and secret are
# generated in /var/lib/calendar/reverb-{key,secret}. rohrpostix proxies /app/
# with WebSocket upgrade and lets /display/ and /storage/ past Anubis.
#
# Backup: nightly database dump plus /var/lib/calendar (APP_KEY, Reverb keys,
# uploaded logos and monitor media) to the borg repo "calendar" (see
# common/backup.nix).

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

    # Read by calendar-setup via LoadCredential, so it can stay root's.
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
    # Appended to the .env, read via LoadCredential. clientId stays null, so
    # the module writes no OIDC_CLIENT_ID itself: Laravel's dotenv is
    # immutable, the first occurrence of a key would win.
    sops.templates."calendar-env" = {
      owner = "root";
      group = "root";
      mode = "0400";
      content = ''
        OIDC_CLIENT_ID="${config.sops.placeholder."calendar-oidc-client-id"}"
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
      # Rebuilt by calendar-setup on every start.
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
        # Images and videos up to 100 MiB (the upstream default); rohrpostix
        # allows 512 MiB.
        maxUploadSize = 100;
        websocket = {
          enable = true;
          # Per client IP, but every connection comes from the reverse proxy:
          # the real per-client limit is set on rohrpostix. This only caps
          # the total, like Reverb's own REVERB_APP_MAX_CONNECTIONS (500).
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
        MAIL_MAILER = "log";
        TRUSTED_PROXIES = cfg.trustedProxies;
        # Recurring events are expanded within this window.
        CALENDAR_SYNC_PAST_DAYS = 30;
        CALENDAR_SYNC_FUTURE_DAYS = 90;
        # Our IdP only sends the groups claim (OIDC_ALLOWED_GROUPS) when
        # the groups scope is requested.
        OIDC_SCOPES = [ "openid" "email" "profile" "groups" ];
      };
      # TLS ends at the reverse proxy; only it may connect.
      nginx.extraConfig = ''
        ${lib.concatMapStrings (ip: "allow ${ip};\n") cfg.trustedProxies}
        deny all;
        # Don't advertise the PHP version.
        fastcgi_hide_header X-Powered-By;
      '';
    };
  };
}
