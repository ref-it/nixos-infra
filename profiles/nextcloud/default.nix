{ config, lib, pkgs, ... }:

let
  cfg = config.profiles.nextcloud;
  borgCacheDir = "/var/lib/nextcloud/.borg-cache";
in
{
  options.profiles.nextcloud = {
    enable = lib.mkEnableOption "Enable the Nextcloud profile";

    fqdn = lib.mkOption {
      type = lib.types.str;
      description = ''
        The FQDN for the nginx vHost of the Nextcloud.
      '';
    };

    anubis = lib.mkEnableOption ''
      Anubis against AI scrapers for the web interface and share links.
      WebDAV, OCS and the other *.php endpoints (sync clients, apps, CalDAV,
      Collabora's WOPI) are not checked'';

    extraDomains = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = ''
        Additional domains under which the Nextcloud shoud be reachable.
      '';
    };

    trustedProxies = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = ''
        Trusted proxies for the Nextcloud.
      '';
    };

    memoryGB = lib.mkOption {
      type = lib.types.ints.positive;
      default = 8;
      description = ''
        Amount of RAM in GiB available to the host. Used to size the
        PostgreSQL memory settings and the PHP-FPM pool; set this to the
        actual memory of the machine.
      '';
    };

    phpWorkers = lib.mkOption {
      type = lib.types.ints.positive;
      default = cfg.memoryGB * 5;
      defaultText = lib.literalExpression "config.profiles.nextcloud.memoryGB * 5";
      description = ''
        Maximum number of PHP-FPM workers (pm.max_children). A worker takes
        roughly 50-150 MiB, memory_limit caps it at 512 MiB.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    networking.firewall.allowedTCPPorts = [ 80 443 ];

    sops.secrets = {
      "borg-passphrase" = {
        owner = "root";
        group = "root";
        mode = "0400";
      };
    };

    services.nginx.virtualHosts."${cfg.fqdn}" = {
      forceSSL = true;
      enableACME = true;

      # Share links also work as /index.php/s/<token>, which goes to the PHP
      # location unchecked by Anubis. Send them to /s/<token> (308 keeps the
      # method, e.g. the password form's POST). Except when "/" (checked)
      # rewrote /s/ to /index.php/s/ itself: it marks the request, variables
      # survive the internal redirect. $uri is normalized, so //index.php
      # or %2E don't get around it.
      locations."/".extraConfig = lib.mkIf cfg.anubis ''
        set $anubis_checked 1;
      '';
      locations."~ \\.php(?:$|/)".extraConfig = lib.mkIf cfg.anubis ''
        uninitialized_variable_warn off;
        set $anubis_share "$anubis_checked:$uri";
        if ($anubis_share ~ "^:/index\.php(/s/.*)$") {
          return 308 $1$is_args$args;
        }
      '';
    };

    # Only "/": the pretty URLs of the web interface (/apps/…, /login,
    # /s/<share>). Everything with .php in the path goes to the PHP location
    # unchecked (/index.php/s/ is redirected above). Not the server level: fastcgi_intercept_errors would turn
    # Nextcloud's own 401s (WebDAV) into redirects to Anubis.
    base.anubis.virtualHosts.${cfg.fqdn} = lib.mkIf cfg.anubis {
      locations = [ "/" ];
      # Desktop client (mirall) and the apps send "Mozilla" too.
      allowUserAgents = [ "mirall/|Nextcloud-" ];
      # Public calendars embedded in other sites: the challenge page must not
      # be framed (X-Frame-Options). Strict, so that /embed/../ doesn't match.
      allowPaths = [ "^/apps/calendar/embed/[A-Za-z0-9-]+(/[A-Za-z0-9-]+)*/?([?].*)?$" ];
    };

    services.nextcloud = {
      enable = true;
      package = pkgs.nextcloud35;
      phpPackage = pkgs.php85;
      https = true;
      hostName = cfg.fqdn;
      autoUpdateApps.enable = true;
      configureRedis = true;
      maxUploadSize = "2048M";
      phpOptions = {
        "opcache.interned_strings_buffer" = "64";
        "opcache.memory_consumption" = "256";
        # Nextcloud plus the extra apps has more than the default 10000 files.
        "opcache.max_accelerated_files" = "20000";
        # Fewer stat() calls. Not validate_timestamps=0: autoUpdateApps
        # replaces files in store-apps.
        "opcache.revalidate_freq" = "60";
        # The module ties memory_limit to maxUploadSize; uploads are
        # streamed and don't need it.
        memory_limit = lib.mkForce "512M";
      };
      # Module default is 120 workers, meant for 4 GiB of RAM.
      poolSettings = {
        "pm" = "dynamic";
        "pm.max_children" = toString cfg.phpWorkers;
        "pm.start_servers" = toString (lib.max 2 (cfg.phpWorkers / 4));
        "pm.min_spare_servers" = toString (lib.max 1 (cfg.phpWorkers / 5));
        "pm.max_spare_servers" = toString (lib.max 2 (cfg.phpWorkers / 2));
        "pm.max_requests" = "1000";
        "pm.status_path" = "/status";
      };
      database.createLocally = true;
      settings = {
        trusted_domains = cfg.extraDomains;
        maintenance_window_start = "2";
        trusted_proxies = cfg.trustedProxies;
        default_phone_region = "DE";
        user_oidc = {
          auto_provision = false;
        };
        mail_sendmailmode = "smtp";
        mail_smtpmode = "smtp";
        mail_smtphost = "imap.fem.tu-ilmenau.de";
        mail_smtpport = 587;
        mail_from_address = "cloud";
        mail_domain = "stura-ilmenau.de";
        mail_smtpauth = true;
        mail_smtpname = "cloud@stura-ilmenau.de";
        "simpleSignUpLink.shown" = false;
        serverid = 1;
      };
      config = {
        dbtype = "pgsql";
      };
      caching.redis = true;
      extraAppsEnable = true;
      extraApps = with config.services.nextcloud.package.packages.apps; {
        inherit calendar contacts deck forms groupfolders polls richdocuments spreed tables tasks user_oidc;
      };
    };

    # Clients get changes pushed instead of polling via PROPFIND. Not
    # bendDomainToLocalhost: Collabora (host network) would then reach the
    # cloud from localhost and fail the WOPI allowlist. Instead the host's
    # own addresses go into trustedProxies.
    services.nextcloud.notify_push.enable = true;

    # Log-in only via OIDC (/login?direct=1 stays as admin fallback).
    # Accounts are named after the entryUUID, which StuMV sends as `sub`.
    systemd.services.nextcloud-setup.script = lib.mkAfter ''
      ${config.services.nextcloud.occ}/bin/nextcloud-occ config:app:set user_oidc provider-1-mappingUid --value=sub
      ${config.services.nextcloud.occ}/bin/nextcloud-occ config:app:set user_oidc allow_multiple_user_backends --value=0
    '';

    services.postgresql.settings = {
      shared_buffers = "${toString (cfg.memoryGB * 256)}MB";
      effective_cache_size = "${toString (cfg.memoryGB * 768)}MB";
      maintenance_work_mem = "${toString (lib.min 2048 (cfg.memoryGB * 64))}MB";
      work_mem = "16MB";
      random_page_cost = "1.1";
      effective_io_concurrency = 200;
    };

    services.postgresqlBackup = {
      enable = true;
      startAt = "*-*-* 03:45:00";
      databases = [ "nextcloud" ];
    };

    # Must exist before the job starts (readWritePaths).
    systemd.tmpfiles.rules = [ "d ${borgCacheDir} 0700 root root -" ];

    services.borgbackup.jobs.nextcloud = {
      user = "root";
      group = "root";
      repo = "ssh://backup:23/./cloud";
      paths = [ "/var/lib/nextcloud" "/var/backup/postgresql/nextcloud.sql.gz" ];
      environment.BORG_CACHE_DIR = borgCacheDir;
      readWritePaths = [ borgCacheDir ];
      exclude = [ borgCacheDir ];
      doInit = false;
      startAt = [ "*-*-* 04:00:00" ];
      encryption.mode = "repokey";
      encryption.passCommand = "cat ${config.sops.secrets."borg-passphrase".path}";
      prune.keep.within = "1y";
      compression = "auto,zstd";
      dateFormat = "+%Y-%m-%d";
      archiveBaseName = "backup";
    };
  };
}
