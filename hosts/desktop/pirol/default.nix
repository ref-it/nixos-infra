{ config, lib, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
  ];

  config = {
    system.stateVersion = "26.11";
    networking.hostName = "pirol";
    base.role = "client";

    boot.loader.systemd-boot.enable = true;
    boot.loader.efi.canTouchEfiVariables = true;

    sops.defaultSopsFile = ./secrets.yaml;

    profiles.desktop-gnome = {
      enable = true;

      localUsers.konsul = {
        description = "Studentischer Konsul";
        backup = true;
        nextcloudSync = true;
      };
    };
  };
}
