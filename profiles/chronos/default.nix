{ config, lib, pkgs, ... }:

let
  cfg = config.profiles.chronos;

  package = pkgs.callPackage ./package.nix { };

  jsonFormat = pkgs.formats.json { };

  templateName = name: "chronos-${name}-calendars.json";
  unitName = name: "chronos-${name}";

  defaultIcons = {
    Band = "🎸";
    DJ = "🎧";
    Lesung = "📖";
    Special = "✨";
    Kitchen = "🍲";
    Meeting = "📅";
    Treffen = "📅";
  };

  calendarsFor = name: icfg: { icons = defaultIcons; } // icfg.settings;

  appCfgFor = name: icfg:
    let
      # The rendered template, with the passwords substituted into it.
      calendarsFile = config.sops.templates.${templateName name}.path;
    in
    (pkgs.formats.ini { }).generate "chronos-${name}-app.cfg" {
      app = {
        timezone = icfg.timezone;
        # Minute field of the APScheduler cron expression driving the sync.
        datacron = icfg.interval;
        app_id = icfg.appId;
      };

      calendars = {
        path = dirOf calendarsFile;
        filename = baseNameOf calendarsFile;
        range_min = icfg.range.min;
        range_max = icfg.range.max;
        prefix_format = "$icons $prefix";
        delete_on_target = true;
      };

      log = {
        path = "/var/log/${unitName name}";
        filename = "application.log";
        level = icfg.logLevel;
        rotation = "d";
        interval = 1;
        backups = 7;
        show_tracebacks = icfg.logLevel == "DEBUG";
      };
    };

  instanceModule = { ... }: {
    options = {
      settings = lib.mkOption {
        type = jsonFormat.type;
        default = { };
        example = lib.literalExpression ''
          {
            calendars = [{
              cal_primary = "https://cloud.example.org/remote.php/dav";
              cal_name = "Veranstaltungen";
              cal_user = "chronos";
              cal_passwd = config.sops.placeholder."chronos-ilsc-passwd";
              time_zone = "Europe/Berlin";
              title_prefix = "ILSC";
              tags = [ "ILSC" ];
            }];
            target = {
              cal_primary = "https://cloud.example.org/remote.php/dav";
              cal_name = "Oeffentlich";
              cal_user = "chronos";
              cal_passwd = config.sops.placeholder."chronos-public-passwd";
              time_zone = "Europe/Berlin";
            };
          }
        '';
        description = ''
          Contents of the `calendars.json` Chronos reads, as an attribute set.
          `calendars` lists the source calendars, `target` is the single
          calendar they are merged into, and `icons` maps event categories to
          the icons put in front of the title.

          Rendered through {option}`sops.templates`, so passwords belong in
          here as `config.sops.placeholder."<secret>"` rather than as literals —
          the generated file would otherwise end up world-readable in the Nix
          store. Only the rendered result, in `/run/secrets/rendered`, carries
          the actual credentials.

          See `README.md` next to this profile for the meaning of the
          individual fields.
        '';
      };

      timezone = lib.mkOption {
        type = lib.types.str;
        default = "Europe/Berlin";
        description = ''
          Timezone used for the scheduler and the target calendar.
        '';
      };

      interval = lib.mkOption {
        type = lib.types.str;
        default = "*/10";
        example = "0,30";
        description = ''
          Minute field of the cron expression that triggers a sync run. If a run
          takes longer than this interval, APScheduler skips the next one and
          logs `maximum number of running instances reached`.
        '';
      };

      range = {
        min = lib.mkOption {
          type = lib.types.int;
          default = -30;
          description = ''
            First day relative to today that is synchronized.
          '';
        };

        max = lib.mkOption {
          type = lib.types.int;
          default = 90;
          description = ''
            Last day relative to today that is synchronized.
          '';
        };
      };

      logLevel = lib.mkOption {
        type = lib.types.enum [ "CRITICAL" "ERROR" "WARNING" "INFO" "DEBUG" ];
        default = "INFO";
        description = ''
          Log level of Chronos. `DEBUG` additionally writes a separate debug log.
        '';
      };

      appId = lib.mkOption {
        type = lib.types.str;
        default = "Chronos";
        description = ''
          Marker Chronos writes into every event it creates (`X-ILSC-ORIGIN`)
          and compares against when deciding whether an event in the target
          calendar is its own.

          Leave this alone. Changing it for an instance that already populated a
          target calendar orphans every event created so far: Chronos stops
          recognizing them, never updates or deletes them again, and creates
          duplicates alongside them.
        '';
      };
    };
  };
in
{
  imports = [ ./clubs.nix ];

  options.profiles.chronos = {
    instances = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule instanceModule);
      default = { };
      description = ''
        Chronos instances to run, one per target calendar. Chronos merges any
        number of source calendars into a single target, so a second instance is
        only needed for a second target.
      '';
    };
  };

  config = lib.mkIf (cfg.instances != { }) {
    assertions = lib.mapAttrsToList
      (name: icfg: {
        assertion = icfg.settings ? target;
        message = ''
          profiles.chronos.instances.${name}.settings.target is not set. Every
          Chronos instance needs exactly one target calendar; without it the
          service fails on startup.
        '';
      })
      cfg.instances;

    # The calendar configuration is assembled here so that only the passwords
    # come from SOPS -- everything else stays reviewable in this repository.
    sops.templates = lib.mapAttrs'
      (name: icfg: lib.nameValuePair (templateName name) {
        content = builtins.toJSON (calendarsFor name icfg);
        owner = "chronos";
        group = "chronos";
        mode = "0400";
        restartUnits = [ "${unitName name}.service" ];
      })
      cfg.instances;

    users.users.chronos = {
      isSystemUser = true;
      group = "chronos";
    };

    users.groups.chronos = { };

    systemd.services = lib.mapAttrs'
      (name: icfg: lib.nameValuePair (unitName name) {
        description = "ILSC Chronos, the CalDAV calendar merger (${name}).";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        wantedBy = [ "multi-user.target" ];

        serviceConfig = {
          Type = "simple";
          ExecStart = "${lib.getExe package} --config ${appCfgFor name icfg}";
          Restart = "always";
          RestartSec = 5;

          User = "chronos";
          Group = "chronos";
          # ICS sources are downloaded to ./tmp, so every instance needs a
          # writable working directory of its own.
          StateDirectory = unitName name;
          WorkingDirectory = "/var/lib/${unitName name}";
          LogsDirectory = unitName name;

          CapabilityBoundingSet = [ "" ];
          DevicePolicy = "closed";
          LockPersonality = true;
          MemoryDenyWriteExecute = true;
          NoNewPrivileges = true;
          PrivateDevices = true;
          PrivateTmp = true;
          ProtectClock = true;
          ProtectControlGroups = true;
          ProtectHome = true;
          ProtectHostname = true;
          ProtectKernelLogs = true;
          ProtectKernelModules = true;
          ProtectKernelTunables = true;
          ProtectProc = "invisible";
          ProtectSystem = "strict";
          RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
          RestrictNamespaces = true;
          RestrictRealtime = true;
          RestrictSUIDSGID = true;
          SystemCallArchitectures = "native";
          SystemCallFilter = [ "@system-service" "~@privileged" "~@resources" ];
        };
      })
      cfg.instances;
  };
}
