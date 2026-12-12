{ config, lib, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
  ];

  config = {
    system.stateVersion = "23.05";

    services.postgresql.package = pkgs.postgresql_18;

    boot.loader.systemd-boot.enable = true;
    boot.loader.efi.canTouchEfiVariables = true;

    networking= {
      hostName = "obelix";
      extraHosts = ''
        10.170.20.118 ldap.stura-ilmenau.de
      '';
    };

    base.primaryIP = "2001:638:904:ffd0::12";

    systemd.network = {
      enable = true;
      networks = {
        "40-ens18" = {
          name = "ens18";
          networkConfig = {
            IPv6AcceptRA = false;
          };
          address = [
            "2001:638:904:ffd0::12/64"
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
            "141.24.220.139/26"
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
            "10.170.20.103/24"
          ];
        };
      };
    };

    sops.defaultSopsFile = ./secrets.yaml;

    services.nginx = {
      virtualHosts = {
        "box.stura.tu-ilmenau.de" = {
          forceSSL = true;
          enableACME = true;
          globalRedirect = "cloud.stura-ilmenau.de";
        };
      };
    };

    profiles.nextcloud = {
      enable = true;
      fqdn = "cloud.stura-ilmenau.de";
      memoryGB = 16;
      # memoryGB * 5 = 80 leaves too little room next to PostgreSQL and Collabora.
      phpWorkers = 50;
      anubis = true;
      # notify_push connects to the public URL from the host itself.
      trustedProxies = [ "2001:638:904:ffd0::12" "141.24.220.139" ];
    };

    profiles.nextcloud-talk-hpb = {
      enable = true;
      fqdn = "cloud.stura-ilmenau.de";
      turnFqdn = "cloud.stura-ilmenau.de";
      nextcloudUrl = "https://cloud.stura-ilmenau.de";
    };

    profiles.collabora = {
      enable = true;
      fqdn = "office.stura-ilmenau.de";
      trustedHosts = [
        "cloud.stura-ilmenau.de"
        "2001:638:904:ffd0::12"
      ];
    };
  };
}
