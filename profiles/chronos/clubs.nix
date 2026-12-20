# Shorthand on top of `profiles.chronos.instances`: one entry per club, each
# with its own source and its own target calendar in a shared Nextcloud.
{ config, lib, ... }:

let
  cfg = config.profiles.chronos;

  placeholder = config.sops.placeholder;

  clubModule = { config, ... }: {
    options = {
      name = lib.mkOption {
        type = lib.types.str;
        example = "ilsc";
        description = ''
          Short name, used for the instance and its secrets
          (`chronos-<name>-*`).
        '';
      };

      sourceDav = lib.mkOption {
        type = lib.types.str;
        example = "https://cloud.example.org/remote.php/dav";
        description = ''
          DAV URL of the source calendar's server, or of the public share if
          {option}`publicCalendar` is set.
        '';
      };

      publicCalendar = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          Display name of the calendar behind a public share. If set, the
          source is read without an account and never written to. If `null`,
          name and credentials come from the `chronos-<name>-source-*` secrets
          and titles and statuses are normalised in the source calendar, too.
        '';
      };

      prefix = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          Prefix of the event titles in the target calendar
          (`<icons> <prefix> | <title>`). Without one, titles are taken as
          they are and get no icons.
        '';
      };

      tags = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = lib.optional (config.prefix != null) config.prefix;
        defaultText = lib.literalExpression "lib.optional (prefix != null) prefix";
        description = "Categories added to the events in the target calendar.";
      };

      defaultLocation = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Location of events that have none of their own.";
      };

      color = lib.mkOption {
        type = lib.types.str;
        default = "lightskyblue";
        description = "CSS color name of the events in the target calendar.";
      };
    };
  };

  secretsFor = club:
    [ "chronos-${club.name}-target-calendar" ]
    ++ lib.optionals (club.publicCalendar == null) [
      "chronos-${club.name}-source-calendar"
      "chronos-${club.name}-source-user"
      "chronos-${club.name}-source-passwd"
    ];

  instanceFor = club: let
    isPublic = club.publicCalendar != null;
    sourceSecret = field: placeholder."chronos-${club.name}-source-${field}";
  in {
    settings = {
      calendars = [({
        cal_primary = club.sourceDav;
        cal_name = if isPublic then club.publicCalendar else sourceSecret "calendar";
        cal_user = if isPublic then "" else sourceSecret "user";
        cal_passwd = if isPublic then "" else sourceSecret "passwd";
        time_zone = "Europe/Berlin";
        ignore_planned = true;
        tags = club.tags;
        tags_excluded = cfg.excludedTags;
        default_location = club.defaultLocation;
        color = club.color;
        sanitize = {
          stati = !isPublic;
          source_icons = !isPublic;
          target_icons = true;
        };
      } // lib.optionalAttrs (club.prefix != null) {
        # Chronos defaults to none (title unchanged).
        title_prefix = club.prefix;
      })];

      target = {
        cal_primary = cfg.targetDav;
        cal_name = placeholder."chronos-${club.name}-target-calendar";
        cal_user = placeholder."chronos-target-user";
        cal_passwd = placeholder."chronos-target-passwd";
        time_zone = "Europe/Berlin";
      };
    };
  };
in
{
  options.profiles.chronos = {
    clubs = lib.mkOption {
      type = lib.types.listOf (lib.types.submodule clubModule);
      default = [ ];
      description = ''
        Clubs whose calendar is synchronized. Every entry becomes an instance of
        its own; the required secrets are declared automatically.
      '';
    };

    targetDav = lib.mkOption {
      type = lib.types.str;
      default = "https://cloud.stura-ilmenau.de/remote.php/dav";
      description = ''
        DAV URL of the Nextcloud holding the target calendars of all
        {option}`clubs`.
      '';
    };

    excludedTags = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "Intern" "Ignore" "Nutzung" ];
      description = ''
        Events of {option}`clubs` with one of these tags never reach a target.
      '';
    };
  };

  config = lib.mkIf (cfg.clubs != [ ]) {
    assertions = [{
      assertion = lib.allUnique (map (c: c.name) cfg.clubs);
      message = "profiles.chronos.clubs: every club needs a unique name.";
    }];

    # Never read by the service itself -- sops-nix substitutes them into the
    # rendered calendar configuration, which is the only file chronos sees.
    sops.secrets = lib.genAttrs
      ([ "chronos-target-user" "chronos-target-passwd" ]
        ++ lib.concatMap secretsFor cfg.clubs)
      (_: { });

    profiles.chronos.instances = lib.listToAttrs
      (map (c: lib.nameValuePair c.name (instanceFor c)) cfg.clubs);
  };
}
