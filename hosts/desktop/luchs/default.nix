{ config, lib, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
  ];

  config = {
    system.stateVersion = "26.11";
    networking.hostName = "luchs";
    base.role = "client";

    boot.loader.systemd-boot.enable = true;
    boot.loader.efi.canTouchEfiVariables = true;

    profiles.desktop-gnome = {
      enable = true;
      guest.enable = true;
    };
  };
}
