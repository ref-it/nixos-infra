{ config, lib, pkgs, ... }:

{
  options.base = {
    role = lib.mkOption {
      type = lib.types.enum [ "server" "laptop" "desktop" ];
      default = "server";
      description = ''
        What the host is. Servers (VMs in the data centre) get a static
        network, nightly upgrades with reboot and are deployed via SSH to
        primaryIP. Laptops and desktops (e.g. public PCs) can always be
        deployed locally (colmena apply-local), via SSH too if primaryIP is
        set, and upgrade without rebooting; see profiles/desktop-gnome.
      '';
    };

    primaryIP = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        Primary IP used for deployment of this host (required for servers).
      '';
    };
  };

  config.assertions = [{
    assertion = config.base.role == "server" -> config.base.primaryIP != null;
    message = "base.primaryIP must be set for servers.";
  }];
}
