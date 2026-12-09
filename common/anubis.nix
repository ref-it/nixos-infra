{ config, lib, ... }:

# Anubis (https://anubis.techaro.lol) against AI scrapers, in nginx's
# subrequest mode: nginx asks Anubis about every request to the given
# locations (auth_request) and sends clients without a valid cookie to its
# challenge page. Other locations of the vhost are not checked, so API and
# sync clients can stay on them. The backend itself is not touched.
#
# Browsers (user agent "Mozilla"/"Opera") get a short proof-of-work once, the
# cookie then holds for a week. Other clients (curl, apps) pass unchallenged,
# known AI crawlers are denied, see Anubis' default policy.

let
  cfg = config.base.anubis;

  instanceName = vhost: lib.replaceStrings [ "." ] [ "-" ] vhost;
  socket = vhost: config.services.anubis.instances.${instanceName vhost}.settings.BIND;
in
{
  options.base.anubis.virtualHosts = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule {
      options.locations = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "/" ];
        description = ''
          Locations of the nginx vhost checked by Anubis, with their exact
          name in services.nginx.virtualHosts.<vhost>.locations. Requests
          handled by other locations pass unchecked.
        '';
      };
      options.allowUserAgents = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "Nextcloud-android" ];
        description = ''
          User agent regexes let through without a challenge, for clients that
          send "Mozilla" but can't solve one (e.g. app clients).
        '';
      };
      options.allowPaths = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "^/api/" ];
        description = ''
          Path regexes let through unchecked, e.g. APIs called by other
          servers (which may not even send a user agent, denied by default).
        '';
      };
    });
    default = { };
    description = ''
      nginx vhosts (attribute names of services.nginx.virtualHosts) protected
      by an Anubis instance each.
    '';
  };

  config = lib.mkIf (cfg.virtualHosts != { }) {
    services.anubis.instances = lib.mapAttrs' (vhost: vhostCfg: lib.nameValuePair (instanceName vhost) {
      settings = {
        # Subrequest mode: Anubis only decides, nginx serves the backend.
        TARGET = " ";
        # The challenge redirects back to these only (no open redirect).
        REDIRECT_DOMAINS = lib.concatStringsSep "," ([ vhost ] ++ config.services.nginx.virtualHosts.${vhost}.serverAliases);
      };
      policy = {
        # Our exceptions first: the first matching ALLOW/DENY decides, and
        # the module would append them after the default rules.
        useDefaultBotRules = false;
        extraBots = lib.imap0 (i: ua: {
          name = "allowed-client-${toString i}";
          user_agent_regex = ua;
          action = "ALLOW";
        }) vhostCfg.allowUserAgents
        ++ lib.imap0 (i: path: {
          name = "allowed-path-${toString i}";
          path_regex = path;
          action = "ALLOW";
        }) vhostCfg.allowPaths
        ++ [ { import = "(data)/meta/default-config.yaml"; } ];
        # nginx treats any 2xx of the subrequest as "allowed", so a denial
        # must not answer 200 (Anubis' default).
        settings.status_codes = {
          CHALLENGE = 200;
          DENY = 403;
        };
      };
    }) cfg.virtualHosts;

    # Access to the instances' unix sockets.
    users.users.nginx.extraGroups = [ "anubis" ];

    services.nginx.virtualHosts = lib.mapAttrs (vhost: vhostCfg: {
      locations = {
        # ^~: Nextcloud has a regex location for /.* paths returning 404.
        "^~ /.within.website/" = {
          proxyPass = "http://unix:${socket vhost}";
          extraConfig = ''
            auth_request off;
            proxy_set_header X-Forwarded-Uri $request_uri;
            proxy_pass_request_body off;
            proxy_set_header Content-Length "";
          '';
        };
        "@redirectToAnubis".extraConfig = ''
          auth_request off;
          return 307 /.within.website/?redir=$scheme://$host$request_uri;
        '';
      } // lib.genAttrs vhostCfg.locations (_: {
        extraConfig = ''
          auth_request /.within.website/x/cmd/anubis/api/check;
          error_page 401 = @redirectToAnubis;
        '';
      });
    }) cfg.virtualHosts;
  };
}
