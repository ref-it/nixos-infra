{ config, lib, pkgs, ... }:

let
  cfg = config.profiles.pretix;
  pretixCfg = config.services.pretix;

  pretix-oidc = pretixCfg.package.python.pkgs.callPackage ./pretix-oidc.nix { };

  pretixPython = pretixCfg.package.python.withPackages (ps: [
    (ps.toPythonModule (pretixCfg.package.override { inherit (pretixCfg) plugins; }))
  ]);

  oidcRulesFile = pkgs.writeText "pretix-oidc-rules.json" (builtins.toJSON {
    attribute = cfg.oidc.groupsClaim;
    organizers = lib.mapAttrsToList (slug: org: {
      inherit slug;
      inherit (org) name;
      teams = lib.mapAttrsToList (name: team: {
        inherit name;
        inherit (team) groups;
        permissions = let
          isAll = p: p == "all";
          limit = p: if isAll p then { } else lib.genAttrs p (_: true);
        in {
          all_events = team.allEvents;
          all_event_permissions = isAll team.eventPermissions;
          limit_event_permissions = limit team.eventPermissions;
          all_organizer_permissions = isAll team.organizerPermissions;
          limit_organizer_permissions = limit team.organizerPermissions;
        };
      }) org.teams;
    }) cfg.oidc.organizers;
  });
in
{
  options.profiles.pretix = {
    enable = lib.mkEnableOption "Enable the Pretix profile";

    fqdn = lib.mkOption {
      type = lib.types.str;
      description = ''
        The FQDN for the nginx vHost of Pretix.
      '';
    };

    oidc = {
      enable = lib.mkEnableOption "OIDC login via the pretix-oidc plugin";

      settings = lib.mkOption {
        type = with lib.types; attrsOf str;
        default = { };
        example = {
          title = "Login mit SSO";
          issuer = "https://sso.example.org/realms/example";
          authorization_endpoint = "https://sso.example.org/realms/example/protocol/openid-connect/auth";
          token_endpoint = "https://sso.example.org/realms/example/protocol/openid-connect/token";
          userinfo_endpoint = "https://sso.example.org/realms/example/protocol/openid-connect/userinfo";
          end_session_endpoint = "https://sso.example.org/realms/example/protocol/openid-connect/logout";
          jwks_uri = "https://sso.example.org/realms/example/protocol/openid-connect/certs";
          scopes = "openid,email,profile";
        };
        description = ''
          Settings for the `[oidc]` section of pretix.cfg. Set the client ID and
          secret as `PRETIX_OIDC_CLIENT_ID` and `PRETIX_OIDC_CLIENT_SECRET` in
          the environment file instead.
        '';
      };

      groupsClaim = lib.mkOption {
        type = lib.types.str;
        default = "groups";
        description = ''
          ID token claim holding the user's groups.
        '';
      };

      staffGroups = lib.mkOption {
        type = with lib.types; listOf str;
        default = [ ];
        description = ''
          Members of these groups become pretix system administrators (staff).
        '';
      };

      organizers = lib.mkOption {
        type = with lib.types; attrsOf (submodule {
          options = {
            name = lib.mkOption {
              type = str;
              description = "Display name of the organizer.";
            };
            teams = lib.mkOption {
              type = attrsOf (submodule {
                options = {
                  groups = lib.mkOption {
                    type = listOf str;
                    default = [ ];
                    description = "Members of these groups are added to the team.";
                  };
                  allEvents = lib.mkOption {
                    type = bool;
                    default = true;
                    description = "Team has access to all events of the organizer.";
                  };
                  eventPermissions = lib.mkOption {
                    type = either (enum [ "all" ]) (listOf str);
                    default = "all";
                    example = [ "event.orders:read" "event.orders:write" ];
                    description = ''
                      Event permissions of the team, see `pretix/base/permissions.py`.
                    '';
                  };
                  organizerPermissions = lib.mkOption {
                    type = either (enum [ "all" ]) (listOf str);
                    default = "all";
                    example = [ "organizer.events:create" ];
                    description = ''
                      Organizer permissions of the team, see `pretix/base/permissions.py`.
                    '';
                  };
                };
              });
              default = { };
              description = "Teams of the organizer, keyed by team name.";
            };
          };
        });
        default = { };
        example = {
          stura = {
            name = "StuRa Ilmenau";
            teams.Administrators.groups = [ "pretix-stura" ];
          };
        };
        description = ''
          Organizers and teams, keyed by organizer slug. Missing ones are created
          and team permissions are set on each start of pretix-web; nothing is
          deleted. OIDC team assignment rules are fully managed: rules created in
          the web interface are removed. Members not in a team's groups are
          removed from that team on their next OIDC login.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable {
    networking.firewall.allowedTCPPorts = [ 80 443 ];

    sops.secrets = {
      # Env file for the service, kept as one multi-line value in secrets.yaml.
      "pretix-env" = {
        owner = "root";
        group = "root";
        mode = "0400";
        restartUnits = [ "pretix-web.service" "pretix-worker.service" ];
      };
      "borg-passphrase" = {
        owner = "root";
        group = "root";
        mode = "0400";
      };
    };

    services.pretix = {
      enable = true;
      gunicorn.extraArgs = [
        "--name=pretix"
        "--workers=8"
      ];
      nginx.domain = cfg.fqdn;
      settings = {
        pretix = {
          instance_name = cfg.fqdn;
          registration = false;
          url = "https://${cfg.fqdn}";
          trust_x_forwarded_proto = true;
          currency = "EUR";
        } // lib.optionalAttrs cfg.oidc.enable {
          auth_backends = "pretix.base.auth.NativeAuthBackend,pretix_oidc.auth.OIDCAuthBackend";
        };
        oidc = lib.mkIf cfg.oidc.enable (cfg.oidc.settings // lib.optionalAttrs (cfg.oidc.staffGroups != [ ]) {
          # the plugin reads staff_scope, not staff_claim as documented
          staff_scope = cfg.oidc.groupsClaim;
          staff_value = lib.concatStringsSep "," cfg.oidc.staffGroups;
        });
        languages = {
          enabled = "de,en";
        };
        locale = {
          default = "de";
          timezone = "Europe/Berlin";
        };
        mail = {
          from = "pretix@stura-ilmenau.de";
          host = "imap.fem.tu-ilmenau.de";
          port = 587;
          tls = "on";
        };
      };
      environmentFile = config.sops.secrets."pretix-env".path;
      plugins = with config.services.pretix.package.plugins; [
        zugferd
      ] ++ lib.optional cfg.oidc.enable pretix-oidc;
    };

    # TLS ends at the reverse proxy. Without this, pretix would send an http://
    # redirect URI to the OIDC provider.
    services.nginx.virtualHosts.${cfg.fqdn}.locations."/".extraConfig = lib.mkForce ''
      proxy_set_header Host $host;
      proxy_set_header X-Forwarded-For $remote_addr;
      proxy_set_header X-Forwarded-Proto https;
    '';

    systemd.services.pretix-web.preStart = lib.mkIf cfg.oidc.enable (lib.mkAfter ''
      ${pretixPython}/bin/python ${./sync-oidc-rules.py} ${oidcRulesFile}
    '');

    services.postgresqlBackup = {
      enable = true;
      startAt = "*-*-* 03:20:00";
      databases = [ "pretix" ];
    };

    services.borgbackup.jobs.pretix = {
      user = "root";
      group = "root";
      repo = "ssh://backup:23/./pretix";
      paths = [ "/var/lib/pretix" "/var/backup/postgresql/pretix.sql.gz" ];
      doInit = false;
      startAt = [ "*-*-* 03:50:00" ];
      encryption.mode = "repokey";
      encryption.passCommand = "cat ${config.sops.secrets."borg-passphrase".path}";
      prune.keep.within = "1y";
      compression = "auto,zstd";
      dateFormat = "+%Y-%m-%d";
      archiveBaseName = "backup";
    };
  };
}
