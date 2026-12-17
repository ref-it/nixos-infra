{ config, lib, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
  ];

  config = {
    system.stateVersion = "23.11";

    boot.loader.systemd-boot.enable = true;
    boot.loader.efi.canTouchEfiVariables = true;

    networking.hostName = "rohrpostix";

    base.primaryIP = "2001:638:904:ffd0::6";

    # Anubis for the vhosts defined directly here (httpProxy entries have
    # their own anubis option).
    base.anubis.virtualHosts."ep.stura-ilmenau.de" = { };
    # Lauti (calendar.stura-ilmenau.de, httpProxy entry with anubis = true).
    base.anubis.virtualHosts."calendar.stura-ilmenau.de".allowPaths = [
      # Subscribed feeds (/ical, /rss, /events/<id>/ical, /groups/<id>/rss,
      # …): calendar apps like Thunderbird send "Mozilla" but can't solve it.
      "/(ical|rss)/?$"
      # Event list embedded in other sites: no challenge inside the iframe,
      # where it depends on third-party cookies. Its CSS, JS and fonts are
      # under /assets/ and would be challenged, too. Strict, so that
      # /assets/../ doesn't match.
      "^/embed/?([?].*)?$"
      "^/assets/([A-Za-z0-9_-][A-Za-z0-9._-]*/)*[A-Za-z0-9_-][A-Za-z0-9._-]*([?].*)?$"
    ];

    systemd.network = {
      enable = true;
      networks = {
        "40-ens18" = {
          name = "ens18";
          networkConfig = {
            IPv6AcceptRA = false;
          };
          address = [
            "2001:638:904:ffd0::6/64"
          ];
          gateway = [
            "2001:638:904:ffd0::1"
          ];
        };
        "50-ens19" = {
          name = "ens19";
          networkConfig = {
            IPv6AcceptRA = false;
          };
          address = [
            "141.24.220.141/26"
          ];
          gateway = [
            "141.24.220.190"
          ];
        };
        "60-ens20" = {
          name = "ens20";
          networkConfig = {
            IPv6AcceptRA = false;
          };
          address = [
            "10.170.20.105/24"
          ];
        };
      };
    };

    services.nginx = {
      virtualHosts = {
        "auth.stura-ilmenau.de" = {
          forceSSL = true;
          enableACME = true;
          locations = {
            "/" = {
              recommendedProxySettings = true;
              proxyPass = "https://10.170.20.106";
            };
            "/admin" = {
              recommendedProxySettings = true;
              proxyPass = "https://10.170.20.106";
              extraConfig = ''
                allow 141.24.0.0/16;
                allow 2001:638:904::/48;
                deny all;
              '';
            };
          };
        };
        "ep.stura-ilmenau.de" = {
          serverAliases = [
            "ep.erstiwiki.de"
          ];
          enableACME = true;
          forceSSL = true;
          locations."/" = {
            proxyPass = "https://10.170.20.113";
            recommendedProxySettings = true;
            proxyWebsockets = true;
          };
          # The HTTP API (/api/1.x/…, /api/2/…) is only used by the DokuWiki
          # etherpad plugin on web-2, which calls it without a user agent:
          # only web-2, and not through Anubis. /api/version-status is
          # requested by the pad page itself and stays under "/".
          locations."~ ^/api/[0-9]" = {
            proxyPass = "https://10.170.20.113";
            recommendedProxySettings = true;
            extraConfig = ''
              allow 141.24.220.54;           # web-2.fem.tu-ilmenau.de
              allow 2001:638:904:ffbf::54;   # web-2.fem.tu-ilmenau.de
              allow 2001:638:904:ffbe::190;  # web-2
              allow 2001:638:904:ffbe::191;  # web-2
              allow 2001:638:904:ffbe::192;  # web-2
              allow 2001:638:904:ffbe::193;  # web-2
              deny all;
            '';
          };
        };
        "help.stura-ilmenau.de" = {
          enableACME = true;
          forceSSL = true;
          locations = {
            "/" = {
              proxyPass = "http://10.170.20.104:3000";
              recommendedProxySettings = true;
            };
            "/ws" = {
              proxyPass = "http://10.170.20.104:6042";
              recommendedProxySettings = true;
              proxyWebsockets = true;
            };
            "/cable" = {
              proxyPass = "http://10.170.20.104:3000";
              recommendedProxySettings = true;
              proxyWebsockets = true;
            };
          };
        };
        "matrix-admin.stura.eu" = {
          enableACME = true;
          forceSSL = true;
          locations."/".root = pkgs.synapse-admin;
        };
        "stura.eu" = {
          serverAliases = [
            "www.stura.eu"
            "stura.rocks"
            "www.stura.rocks"
          ];
          enableACME = true;
          forceSSL = true;
          locations = {
            "= /".return = "301 https://hub.stura-ilmenau.de/p/1";
            "/".return = "301 https://www.stura-ilmenau.de$request_uri";
          };
        };
      };
    };

    profiles.reverse-proxy = {
      enable = true;
      allowedIPs = [
        "141.24.44.128/25"
        "2001:638:904:ffd0::/64"
      ];
      httpProxy = [
        {
          sources = [
            "calendar.stura-ilmenau.de"
          ];
          target = "http://10.170.20.121";
          anubis = true;
        }
        {
          sources = [
            "hedgedoc.stura-ilmenau.de"
          ];
          target = "https://10.170.20.114";
          anubis = true;
        }
        {
          sources = [
            "matrix.stura.eu"
          ];
          unrestrictedLocations = [ "~ ^(/_matrix|/_synapse/client|/_synapse/admin)" ];
          target = "http://10.170.20.107:8008";
        }
        {
          sources = [
            "events.stura-ilmenau.de"
          ];
          target = "http://10.170.20.112";
        }
        {
          sources = [
            "vault.stura-ilmenau.de"
          ];
          target = "https://10.170.20.120";
          websocket = {
            enable = true;
            target = "https://10.170.20.120";
            locations = [ "/" ];
          };
        }
      ];
      redirectPermanent = [
        {
          sources = [
            "stura.tu-ilmenau.de"
            "www.stura.tu-ilmenau.de"
            "studierendenrat.de"
            "www.studierendenrat.de"
          ];
          target = "www.stura-ilmenau.de";
        }
        {
          sources = [
            "cloud.stura.eu"
            "cloud.stura.tu-ilmenau.de"
            "cloud9.stura-ilmenau.de"
            "wolke7.stura-ilmenau.de"
          ];
          target = "cloud.stura-ilmenau.de";
        }
        {
          sources = [
            "fachschaftsrat-ei.de"
            "www.fachschaftsrat-ei.de"
          ];
          target = "fsr-ei.de";
        }
        {
          sources = [
            "fachschaftsrat-ia.de"
            "www.fachschaftsrat-ia.de"
          ];
          target = "fsr-ia.de";
        }
        {
          sources = [
            "fachschaftsrat-mb.de"
            "www.fachschaftsrat-mb.de"
          ];
          target = "fsr-mb.de";
        }
        {
          sources = [
            "fachschaftsrat-mn.de"
            "www.fachschaftsrat-mn.de"
          ];
          target = "fsr-mn.de";
        }
        {
          sources = [
            "fachschaftsrat-wm.de"
            "www.fachschaftsrat-wm.de"
          ];
          target = "fsr-wm.de";
        }
        {
          sources = [
            "finanzen.stura.eu"
          ];
          target = "finanzen.stura-ilmenau.de";
        }
        {
          sources = [
            "helfer.stura.tu-ilmenau.de"
            "helper.stura.tu-ilmenau.de"
          ];
          target = "helfer.stura-ilmenau.de";
        }
        {
          sources = [
            "kalender.stura.tu-ilmenau.de"
          ];
          target = "calendar.stura-ilmenau.de";
        }
        {
          sources = [
            "kurz.erstiwoche.de"
          ];
          target = "www.erstiwoche.de";
        }
        {
          sources = [
            "ordnungen.stura.eu"
          ];
          target = "ordnungen.stura-ilmenau.de";
        }
        {
          sources = [
            "protokoll.stura.tu-ilmenau.de"
          ];
          target = "protokoll.stura-ilmenau.de";
        }
        {
          sources = [
            "stubra.de"
            "www.stubra.de"
            "studentenbeirat.de"
            "www.studentenbeirat.de"
          ];
          target = "www.studierendenbeirat.de";
        }
        {
          sources = [
            "wahlen.stura.tu-ilmenau.de"
          ];
          target = "wahlen.stura-ilmenau.de";
        }
        {
          sources = [
            "wiki.stura.tu-ilmenau.de"
          ];
          target = "wiki.stura-ilmenau.de";
        }
      ];
      streamProxy = [
        {
          proto = "tcp";
          port = 1022;
          target = "10.170.20.101:22";
        }
      ];
    };
  };
}
