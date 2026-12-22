{ config, lib, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
  ];

  config = {
    system.stateVersion = "25.11";

    boot.loader.systemd-boot.enable = true;
    boot.loader.efi.canTouchEfiVariables = true;

    networking.hostName = "troubadix";

    base.primaryIP = "2001:638:904:ffd0::22";

    systemd.network = {
      enable = true;
      networks = {
        "40-ens18" = {
          name = "ens18";
          networkConfig = {
            IPv6AcceptRA = false;
          };
          address = [
            "2001:638:904:ffd0::22/64"
          ];
          gateway = [
            "2001:638:904:ffd0::1"
          ];
        };
      };
    };

    sops.defaultSopsFile = ./secrets.yaml;

    profiles.matrix = {
      enable = true;
      fqdn = "stura.eu";
      # rohrpostix proxies matrix.stura.eu to Synapse
      publicBaseurl = "https://matrix.stura.eu/";
      webClients = [ "https://element.stura-ilmenau.de/" ];
      # rohrpostix proxies element.stura-ilmenau.de here
      element.enable = true;

      oidc = {
        enable = true;
        issuer = "https://irma.stura-ilmenau.de/stura";
      };

      ldapSync = {
        enable = true;
        botUser = "@room-sync:stura.eu";
        rooms = {
          # "#vorstand:stura.eu".groups = [ "vorstand" ];
        };
      };
    };
  };
}
