{ config, lib, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
  ];

  config = {
    system.stateVersion = "26.05";

    boot.loader.systemd-boot.enable = true;
    boot.loader.efi.canTouchEfiVariables = true;

    networking.hostName = "idefix";

    base.primaryIP = "2001:638:904:ffd0::16";

    systemd.network = {
      enable = true;
      networks = {
        "40-ens18" = {
          name = "ens18";
          networkConfig = {
            IPv6AcceptRA = false;
          };
          address = [
            "2001:638:904:ffd0::16/64"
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
            "10.170.20.121/24"
          ];
        };
      };
    };

    sops.defaultSopsFile = ./secrets.yaml;

    profiles.chronos.clubs = [
      {
        name = "ilsc";
        sourceDav = "https://ilsc.cloud/remote.php/dav/public-calendars/dWAN5ZRCyr5zJeoS/";
        publicCalendar = "ILSC-Programm (Chronos)";
        prefix = "ILSC e.V.";
        tags = [ "ILSC" ];
        defaultLocation = "";
        color = "cornflowerblue";
      }
    ];

    profiles.lauti = {
      enable = true;
      fqdn = "calendar.stura-ilmenau.de";
    };
  };
}
