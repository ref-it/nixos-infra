{ config, lib, pkgs, ... }:

let
  cfg = config.profiles.reverse-proxy;
in
{
  options.profiles.reverse-proxy = {
    enable = lib.mkEnableOption "reverse-proxy";

    allowedIPs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = ''
        List of IP addresses that can access restricted locations.
      '';
    };

    httpProxy = lib.mkOption {
      description = "HTTP proxy configs";
      type = lib.types.listOf (lib.types.submodule {
        options = {
          sources = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            description = ''
              Domains for this reverse proxy.
              The first domain in the list will be used as the server name.
            '';
          };
          target = lib.mkOption {
            type = lib.types.str;
            description = "Target of the reverse proxy.";
          };
          extraConfig = lib.mkOption {
            type = lib.types.lines;
            default = "";
            description = ''
              Extra config for the nginx location of the proxy.
            '';
          };
          unrestrictedLocations = lib.mkOption {
            type = lib.types.nullOr (lib.types.listOf lib.types.str);
            default = null;
            description = ''
              Explicit forwarded unrestricted locations.
              If set, only the given locations will be proxied.
            '';
          };
          anubis = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = ''
              Check requests to "/" with Anubis against AI scrapers (see
              common/anubis.nix). Needs unrestrictedLocations = null. Only
              for browser-facing sites: clients that send "Mozilla" but
              can't solve a challenge are locked out.
            '';
          };
          restrictedLocations = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [];
            description = ''
              Locations with IP limitations to StuRa IPs.
            '';
          };
          websocket = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = ''
                Enable websocket proxying.
              '';
            };
            target = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = ''
                Proxy target for the websocket.
              '';
            };
            locations = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              description = ''
                Locations to forward to the websocket.
              '';
            };
          };
        };
      });
    };

    streamProxy = lib.mkOption {
      description = "Stream proxy configs";
      type = lib.types.listOf (lib.types.submodule {
        options = {
          proto = lib.mkOption {
            type = lib.types.enum [ "tcp" "udp" ];
            description = ''
              Protocol to proxy.
            '';
          };
          port = lib.mkOption {
            type = lib.types.port;
            description = "Port to listen on for the proxy.";
          };
          target = lib.mkOption {
            type = lib.types.str;
            description = "Target of the stream proxy.";
          };
        };
      });
    };
    redirectPermanent = lib.mkOption {
      description = "Redirect Permanent configs";
      type = lib.types.listOf (lib.types.submodule {
        options = {
          sources = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            description = ''
              Domains for this redirect.
              The first domain in the list will be used as the server name.
            '';
          };
          target = lib.mkOption {
            type = lib.types.str;
            description = "Target of the redirect.";
          };
        };
      });
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = map (x: {
      assertion = !x.anubis || x.unrestrictedLocations == null;
      message = "profiles.reverse-proxy.httpProxy (${builtins.head x.sources}): anubis needs unrestrictedLocations = null.";
    }) cfg.httpProxy;

    base.anubis.virtualHosts = lib.listToAttrs (map (x: lib.nameValuePair (builtins.head x.sources) { })
      (builtins.filter (x: x.anubis) cfg.httpProxy));

    networking.firewall.allowedTCPPorts = [ 80 443 ] ++
      (builtins.map (x: x.port) (builtins.filter (x: x.proto == "tcp") cfg.streamProxy));
    networking.firewall.allowedUDPPorts = builtins.map (x: x.port) (builtins.filter (x: x.proto == "udp") cfg.streamProxy);

    services.nginx = {
      enable = true; 
      recommendedProxySettings = true;
      streamConfig = lib.concatStringsSep "\n" (builtins.map (x: let 
        listen = if x.proto == "tcp" then "${toString x.port}" else "${toString x.port} udp";
      in ''
        server {
          listen ${listen};
          listen [::]:${listen};
          proxy_pass ${x.target}; 
        }
      '') cfg.streamProxy);
      virtualHosts = lib.listToAttrs (builtins.map (x: let
        serverName = builtins.head x.sources;
        aliases = lib.drop 1 x.sources;
        unrestrictedLocations = if (x.unrestrictedLocations != null) then (lib.listToAttrs (builtins.map (y: {
          name = y;
          value = {
            proxyPass = x.target;
            extraConfig = ''
              proxy_ssl_verify off;
            '' + x.extraConfig;
          };
        }) x.unrestrictedLocations)) else null;
        restrictedLocations = lib.listToAttrs (builtins.map (y: {
          name = y;
          value = {
            proxyPass = x.target;
            extraConfig = ''
              proxy_ssl_verify off;
              ${lib.concatStringsSep "\n" (builtins.map (z: "allow " + z + ";") cfg.allowedIPs)}
              deny all;
            '' + x.extraConfig;
          };
        }) x.restrictedLocations);
        websocketLocations = lib.listToAttrs (builtins.map (y: {
          name = y;
          value = {
            proxyPass = if x.websocket.target != null then x.websocket.target else x.target;
            extraConfig = ''
              proxy_ssl_verify off;
              proxy_http_version 1.1;
              proxy_set_header Upgrade $http_upgrade;
              proxy_set_header Connection "Upgrade";
            '' + x.extraConfig;
          };
        }) x.websocket.locations);
      in {
        name = serverName;
        value = {
          serverAliases = aliases;
          enableACME = true;
          forceSSL = true;
          locations = if (x.unrestrictedLocations == null) then {
            "/" = {
              proxyPass = x.target;
              extraConfig = ''
                proxy_ssl_verify off;
              '' + x.extraConfig;
            };
          } else unrestrictedLocations
          // restrictedLocations
          // (if x.websocket.enable then websocketLocations else {});
          extraConfig = ''
            client_max_body_size 512M;
          '';
        };
      }) cfg.httpProxy
      ++ builtins.map (x: let
        serverName = builtins.head x.sources;
        aliases = lib.drop 1 x.sources;
        target = x.target;
      in {
        name = serverName;
        value = {
          serverAliases = aliases;
          enableACME = true;
          forceSSL = true;
          globalRedirect = target;
        };
      }
      ) cfg.redirectPermanent);
    };
  };
}
