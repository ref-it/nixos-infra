{ config, lib, pkgs, ... }:

let
  cfg = config.profiles.etherpad;
  ociImages = import ../../oci-images { inherit lib pkgs; };

  port = 9001;
  root = "/opt/etherpad-lite";
  dataDir = "/var/lib/etherpad";

  uid = 1005;
  gid = 995;

  settings = pkgs.writeText "etherpad-settings.json" (builtins.toJSON {
    ip = "127.0.0.1";
    inherit port;

    dbType = "postgres";
    dbSettings = {
      host = "/run/postgresql";
      database = "etherpad";
      user = "etherpad";
    };

    authenticationMethod = "apikey";
    requireSession = true;
    editOnly = true;
    showRecentPads = false;
    enablePluginPadOptions = false;

    users.refit = {
      password = "\${ADMIN_PASSWORD}";
      is_admin = true;
    };

    skinVariants = "light-toolbar super-light-editor light-background full-width-editor";
    padOptions.useMonospaceFont = true;
    toolbar = {
      left = [ ];
      right = [
        [ "undo" "redo" ]
        [ "importexport" "timeslider" "savedrevision" ]
        [ "settings" ]
        [ "showusers" ]
      ];
      timeslider = [
        [ "timeslider_export" "timeslider_returnToPad" ]
      ];
    };
  });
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
      "etherpad-apikey" = {
        owner = "etherpad";
        group = "etherpad";
        mode = "0400";
        restartUnits = [ "podman-etherpad.service" ];
      };
      "etherpad-env" = {
        restartUnits = [ "podman-etherpad.service" ];
      };
    };

    users.users.etherpad = {
      isSystemUser = true;
      inherit uid;
      group = "etherpad";
      home = dataDir;
    };
    users.groups.etherpad.gid = gid;

    systemd.tmpfiles.settings."10-etherpad".${dataDir}.d = {
      user = "etherpad";
      group = "etherpad";
      mode = "0750";
    };

    services.postgresql = {
      enable = true;
      ensureDatabases = [ "etherpad" ];
      ensureUsers = [{
        name = "etherpad";
        ensureDBOwnership = true;
      }];
    };

    virtualisation.oci-containers.containers.etherpad = {
      inherit (ociImages.etherpad) image imageFile;
      user = "${toString uid}:${toString gid}";
      environmentFiles = [ config.sops.secrets."etherpad-env".path ];
      environment.NODE_ENV = "production";
      volumes = [
        "${settings}:${root}/settings.json:ro"
        "${config.sops.secrets."etherpad-apikey".path}:${root}/APIKEY.txt:ro"
        "${dataDir}:${root}/var"
        "/run/postgresql:/run/postgresql"
      ];
      extraOptions = [ "--network=host" ];
    };
    systemd.services.podman-etherpad = {
      after = [ "postgresql.target" ];
      requires = [ "postgresql.target" ];
    };

    services.nginx = {
      enable = true;
      virtualHosts."${cfg.fqdn}" = {
        serverAliases = cfg.aliasDomains;
        forceSSL = true;
        sslCertificate = config.sops.secrets."tls-cert".path;
        sslCertificateKey = config.sops.secrets."tls-cert-key".path;
        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString port}";
          proxyWebsockets = true;
          extraConfig = ''
            allow 10.170.20.105;
            deny all;
          '';
        };
      };
    };
  };
}
