{ config, lib, pkgs, ... }:

let
  cfg = config.profiles.matrix;
  syncCfg = cfg.ldapSync;

  # Synapse stores OIDC logins as external IDs of this provider.
  oidcIdpId = "stumv";

  syncConfigFile = pkgs.writeText "matrix-ldap-sync.json" (builtins.toJSON {
    serverName = cfg.fqdn;
    matrixUrl = "http://127.0.0.1:8008";
    authProvider = "oidc-${oidcIdpId}";
    inherit (syncCfg) botUser exempt rooms;
    ldap = {
      inherit (syncCfg.ldap) uri bindDn groupBaseDn;
      caFile = "/etc/ssl/certs/ca-certificates.crt";
    };
  });

  syncPython = pkgs.python3.withPackages (ps: [ ps.ldap3 ]);

  # Also for manual runs as root, e.g. `matrix-ldap-sync --dry-run`.
  syncCommand = pkgs.writeShellScriptBin "matrix-ldap-sync" ''
    set -euo pipefail
    if [ -z "''${MATRIX_TOKEN:-}" ]; then
      set -a
      . ${config.sops.secrets."matrix-ldap-sync-env".path}
      set +a
    fi
    exec ${syncPython}/bin/python ${./ldap-sync.py} ${syncConfigFile} "$@"
  '';
in
{
  options.profiles.matrix = {
    enable = lib.mkEnableOption "matrix server";

    fqdn = lib.mkOption {
      type = lib.types.str;
      description = "FQDN of the Matrix-Server";
    };

    publicBaseurl = lib.mkOption {
      type = lib.types.str;
      default = "https://${cfg.fqdn}/";
      defaultText = lib.literalExpression ''"https://''${fqdn}/"'';
      description = ''
        Public URL of the client API. The OIDC callback is
        `<publicBaseurl>_synapse/client/oidc/callback`.
      '';
    };

    webClients = lib.mkOption {
      type = with lib.types; listOf str;
      default = [ ];
      example = [ "https://element.example.org/" ];
      description = ''
        Web clients SSO may return to without a confirmation page
        (`sso.client_whitelist`).
      '';
    };

    element = {
      enable = lib.mkEnableOption ''
        Element Web, served by nginx on `port` for the reverse proxy (from
        10.170.20.0/24). Add its public URL to `webClients`
      '';

      port = lib.mkOption {
        type = lib.types.port;
        default = 8080;
        description = "Port nginx serves Element Web on.";
      };
    };

    oidc = {
      enable = lib.mkEnableOption ''
        login via StuMV (OIDC) only: registration and password login are
        disabled. Accounts are named after `preferred_username` (the LDAP uid)
        and linked by `sub` (the entryUUID). Set the client ID and secret in
        the sops secrets `synapse-oidc-client-id` and
        `synapse-oidc-client-secret`
      '';

      issuer = lib.mkOption {
        type = lib.types.str;
        example = "https://irma.stura-ilmenau.de/stura";
        description = "Issuer of the StuMV realm, its discovery document is read from there.";
      };
    };

    ldapSync = {
      enable = lib.mkEnableOption ''
        syncing LDAP groups into rooms: members of a room's groups get an
        account (created in advance) and are joined, everyone else is kicked.
        Set `LDAP_PASSWORD` and `MATRIX_TOKEN` (of `botUser`) in the sops
        secret `matrix-ldap-sync-env`
      '';

      ldap = {
        uri = lib.mkOption {
          type = lib.types.str;
          default = "ldaps://ldap.stura-ilmenau.de";
          description = "LDAP server.";
        };

        bindDn = lib.mkOption {
          type = lib.types.str;
          default = "cn=matrix,ou=Services,ou=stura,ou=Communities,dc=stura-ilmenau,dc=de";
          description = "Service account the sync binds as (read access to the realm).";
        };

        groupBaseDn = lib.mkOption {
          type = lib.types.str;
          default = "ou=Groups,ou=stura,ou=Communities,dc=stura-ilmenau,dc=de";
          description = "Where the groups are, StuMV's Rechtegruppen of the realm.";
        };
      };

      botUser = lib.mkOption {
        type = lib.types.str;
        example = "@room-sync:stura.eu";
        description = ''
          Server admin the sync acts as. Must be in every synced room with the
          power to invite and kick.
        '';
      };

      exempt = lib.mkOption {
        type = with lib.types; listOf str;
        default = [ ];
        description = "Matrix IDs never kicked from any synced room.";
      };

      interval = lib.mkOption {
        type = lib.types.str;
        default = "*:0/15";
        description = "When to sync (systemd OnCalendar).";
      };

      rooms = lib.mkOption {
        type = with lib.types; attrsOf (submodule {
          options = {
            groups = lib.mkOption {
              type = listOf str;
              description = "LDAP groups (cn) whose direct members belong in the room.";
            };
            exempt = lib.mkOption {
              type = listOf str;
              default = [ ];
              description = "Matrix IDs never kicked from this room.";
            };
          };
        });
        default = { };
        example = {
          "#vorstand:stura.eu".groups = [ "vorstand" ];
        };
        description = ''
          Synced rooms, keyed by room ID or alias. Removing a room stops its
          sync, nobody is kicked then. If a group can't be read, the room is
          left unchanged.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      sops.secrets = {
        "synapse-secret-config" = {
          owner = "matrix-synapse";
          group = "matrix-synapse";
          mode = "0400";

          restartUnits = [ "matrix-synapse.service" ];
        };
      };

      networking.firewall.extraInputRules = ''
        ip saddr 10.170.20.0/24 tcp dport 8008 accept
      '';

      environment.systemPackages = [ pkgs.matrix-synapse ];

      services.postgresql = {
        enable = true;
        package = pkgs.postgresql_16;
        initdbArgs = [
          "--locale=C"
          "--encoding=UTF8"
        ];
        ensureDatabases = [ "matrix-synapse" ];
        ensureUsers = [
          {
            name = "matrix-synapse";
            ensureDBOwnership = true;
          }
        ];
      };

      services.matrix-synapse = {
        enable = true;
        withJemalloc = true;
        extraConfigFiles = [
          config.sops.secrets."synapse-secret-config".path
        ];
        settings = {
          server_name = cfg.fqdn;
          public_baseurl = cfg.publicBaseurl;
          sso.client_whitelist = cfg.webClients;
          database.name = "psycopg2";
          max_upload_size = "100M";
          listeners = [
            { port = 8008;
              bind_addresses = [ "0.0.0.0" ];
              type = "http";
              tls = false;
              x_forwarded = true;
              resources = [ {
                names = [ "client" "federation" ];
                compress = true;
              } ];
            }
          ];
        } // lib.optionalAttrs (!cfg.oidc.enable) {
          enable_registration = true;
          allowed_local_3pids = [
            {
              medium = "email";
              pattern = "^[^@]+@tu-ilmenau\.de$";
            }
          ];
          registrations_require_3pid = [ "email" ];
        };
      };
    }

    (lib.mkIf cfg.element.enable {
      networking.firewall.extraInputRules = ''
        ip saddr 10.170.20.0/24 tcp dport ${toString cfg.element.port} accept
      '';

      services.nginx = {
        enable = true;
        virtualHosts.element = {
          listen = [ { addr = "0.0.0.0"; port = cfg.element.port; } ];
          root = pkgs.element-web.override {
            conf = {
              default_server_config."m.homeserver" = {
                base_url = lib.removeSuffix "/" cfg.publicBaseurl;
                server_name = cfg.fqdn;
              };
              disable_custom_urls = true;
              disable_guests = true;
              disable_3pid_login = cfg.oidc.enable;
              # Login only via StuMV: skip Element's login page.
              sso_redirect_options.immediate = cfg.oidc.enable;
              default_country_code = "DE";
              room_directory.servers = [ cfg.fqdn ];
              # no integration manager (Scalar by element.io)
              integrations_ui_url = null;
              integrations_rest_url = null;
              integrations_widgets_urls = null;
            };
          };
          extraConfig = ''
            add_header X-Frame-Options SAMEORIGIN;
            add_header X-Content-Type-Options nosniff;
            add_header Content-Security-Policy "frame-ancestors 'self'";
          '';
        };
      };
    })

    (lib.mkIf cfg.oidc.enable {
      sops.secrets."synapse-oidc-client-secret" = {
        owner = "matrix-synapse";
        group = "matrix-synapse";
        mode = "0400";
        restartUnits = [ "matrix-synapse.service" ];
      };
      # Only read into the template below.
      sops.secrets."synapse-oidc-client-id" = {
        owner = "root";
        group = "root";
        mode = "0400";
      };

      # Synapse has no client_id_path, so the provider goes into an extra
      # config file with the ID filled in by sops (JSON is YAML). Its
      # top-level keys override the generated config.
      sops.templates."synapse-oidc.yaml" = {
        owner = "matrix-synapse";
        group = "matrix-synapse";
        mode = "0400";
        restartUnits = [ "matrix-synapse.service" ];
        content = builtins.toJSON {
          oidc_providers = [
            {
              idp_id = oidcIdpId;
              idp_name = "StuMV";
              discover = true;
              inherit (cfg.oidc) issuer;
              client_id = config.sops.placeholder."synapse-oidc-client-id";
              client_secret_path = config.sops.secrets."synapse-oidc-client-secret".path;
              client_auth_method = "client_secret_post";
              pkce_method = "always";
              scopes = [ "openid" "profile" "email" ];
              backchannel_logout_enabled = true;
              user_mapping_provider.config = {
                subject_claim = "sub";
                localpart_template = "{{ user.preferred_username | lower }}";
                display_name_template = "{{ user.name }}";
                email_template = "{{ user.email }}";
              };
            }
          ];
        };
      };

      services.matrix-synapse = {
        extraConfigFiles = [ config.sops.templates."synapse-oidc.yaml".path ];
        settings = {
          enable_registration = false;
          password_config.enabled = false;
        };
      };
    })

    (lib.mkIf syncCfg.enable {
      assertions = [{
        assertion = cfg.oidc.enable;
        message = "profiles.matrix.ldapSync links the accounts it creates to the OIDC login, enable profiles.matrix.oidc.";
      }];

      sops.secrets."matrix-ldap-sync-env" = {
        owner = "root";
        group = "root";
        mode = "0400";
      };

      environment.systemPackages = [ syncCommand ];

      systemd.services.matrix-ldap-sync = {
        description = "Sync LDAP groups into Matrix rooms";
        after = [ "matrix-synapse.service" "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${syncCommand}/bin/matrix-ldap-sync";
          EnvironmentFile = config.sops.secrets."matrix-ldap-sync-env".path;
          DynamicUser = true;
          CapabilityBoundingSet = "";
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
          # AF_UNIX: name resolution via nscd
          RestrictAddressFamilies = [ "AF_UNIX" "AF_INET" "AF_INET6" ];
          RestrictNamespaces = true;
          RestrictRealtime = true;
          RestrictSUIDSGID = true;
          SystemCallArchitectures = "native";
          SystemCallFilter = [ "@system-service" "~@privileged" "~@resources" ];
          UMask = "0077";
        };
      };

      systemd.timers.matrix-ldap-sync = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = syncCfg.interval;
          RandomizedDelaySec = 60;
        };
      };
    })
  ]);
}
