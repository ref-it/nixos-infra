{ config, lib, ... }:

# CrowdSec: reads the logs (SSH, nginx), detects attack patterns (scanners,
# brute force, known exploits) and blocks the IPs in nftables for all
# services of the host. Local detection only: no Central API, so no
# community blocklist and nothing is sent to CrowdSec.
#
# Blocked IPs and why:
#   sudo cscli decisions list
#   sudo cscli alerts list
# Unblock an IP: sudo cscli decisions delete --ip <ip>
# base.crowdsec.simulation only records decisions, e.g. to test new rules.

let
  cfg = config.base.crowdsec;
in
{
  options.base.crowdsec = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = config.base.role == "server";
      defaultText = lib.literalExpression ''config.base.role == "server"'';
      description = "CrowdSec with the nftables bouncer";
    };

    simulation = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Only record decisions, don't block.";
    };

    whitelist = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "141.24.0.0/16"
        "2001:638:904::/48"
        "10.170.20.0/24"
      ];
      description = "Ranges (CIDR) that are never blocked.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.crowdsec = {
      enable = true;
      autoUpdateService = true;

      hub.collections = [
        "crowdsecurity/linux" # sshd, whitelists of private ranges
      ] ++ lib.optional config.services.nginx.enable "crowdsecurity/nginx"; # incl. base-http-scenarios, http-cve

      settings = {
        # 8080 (the default) is taken by the Talk signaling server on obelix.
        config.api.server.listen_uri = "127.0.0.1:6442";

        simulation.simulation = cfg.simulation;

        acquisitions = [
          {
            source = "journalctl";
            journalctl_filter = [ "_SYSTEMD_UNIT=sshd.service" ];
            labels.type = "syslog";
          }
        ] ++ lib.optional config.services.nginx.enable {
          source = "file";
          filenames = [ "/var/log/nginx/access.log" ];
          labels.type = "nginx";
        };

        parsers.s02Enrich = [
          {
            name = "stura/whitelist";
            description = "Never block our own networks";
            whitelist = {
              reason = "own networks";
              cidr = cfg.whitelist;
            };
          }
        ] ++ lib.optional config.services.nextcloud.enable {
          # A client's first sync looks like a crawler. Nextcloud answers
          # wrong credentials with 401, so only successful requests count.
          name = "stura/whitelist-nextcloud-clients";
          description = "Authenticated Nextcloud client requests";
          whitelist = {
            reason = "authenticated nextcloud client";
            expression = [
              "evt.Meta.service == 'http' && evt.Parsed.remote_user not in ['', '-'] && evt.Meta.http_status matches '^[23]' && (evt.Meta.http_path startsWith '/remote.php/' || evt.Meta.http_path startsWith '/ocs/')"
            ];
          };
        };
      };

      # nginx' logs are readable by its group only. Setting this replaces the
      # default, which is needed for the SSH journal.
      extraGroups = [ "systemd-journal" ] ++ lib.optional config.services.nginx.enable "nginx";
      readOnlyPaths = lib.optional config.services.nginx.enable "/var/log/nginx";
    };

    services.crowdsec-firewall-bouncer.enable = true;
  };
}
