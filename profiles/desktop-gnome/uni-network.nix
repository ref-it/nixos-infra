{ config, lib, pkgs, ... }:

let
  cfg = config.profiles.desktop-gnome;
in
{
  options.profiles.desktop-gnome = {
    uniStaticIPv4 = lib.mkOption {
      type = lib.types.nullOr (lib.types.submodule {
        options = {
          address = lib.mkOption {
            type = lib.types.str;
            example = "141.24.208.51/24";
            description = "The registered address, with prefix length.";
          };
          gateway = lib.mkOption {
            type = lib.types.str;
            example = "141.24.208.1";
            description = "Gateway of that subnet.";
          };
          nameservers = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ "141.24.40.3" "141.24.40.4" ];
            description = "DNS servers.";
          };
          macAddressFromSecret = lib.mkEnableOption ''
            a MAC address other than the network card's own, e.g. the one
            registered for a replaced PC. It is the host secret
            "uni-mac-address" (xx:xx:xx:xx:xx:xx): together with the address
            it gives access to the network, so it stays out of this public
            repository
          '';
        };
      });
      default = null;
      description = ''
        Fixed address registered for this PC in the university network, so
        it needs no personal network login. Set on every wired connection,
        so only for PCs that stay where they are. Also used as
        base.primaryIP.
      '';
    };
  };

  config = lib.mkIf (cfg.enable && cfg.uniStaticIPv4 != null) (lib.mkMerge [ {
    # A profile for every Ethernet device (no interface name). NetworkManager
    # would otherwise create its own DHCP one first. IPv6 stays automatic.
    networking.networkmanager.settings.main.no-auto-default = "*";
    networking.networkmanager.ensureProfiles.profiles.uni-lan = {
      connection = {
        id = "Uni-Netz";
        type = "ethernet";
        autoconnect-priority = 100;
      };
      ipv4 = {
        method = "manual";
        address1 = "${cfg.uniStaticIPv4.address},${cfg.uniStaticIPv4.gateway}";
        dns = lib.concatMapStrings (ns: "${ns};") cfg.uniStaticIPv4.nameservers;
      };
      ipv6.method = "auto";
    } // lib.optionalAttrs cfg.uniStaticIPv4.macAddressFromSecret {
      # Filled in from environmentFiles when the profile is written.
      ethernet.cloned-mac-address = "$UNI_MAC_ADDRESS";
    };
    base.primaryIP = lib.mkDefault (lib.head (lib.splitString "/" cfg.uniStaticIPv4.address));
  }

  (lib.mkIf cfg.uniStaticIPv4.macAddressFromSecret {
    sops.secrets."uni-mac-address" = { };
    sops.templates."uni-lan.env" = {
      content = "UNI_MAC_ADDRESS=${config.sops.placeholder."uni-mac-address"}";
      restartUnits = [ "NetworkManager-ensure-profiles.service" ];
    };
    networking.networkmanager.ensureProfiles.environmentFiles = [
      config.sops.templates."uni-lan.env".path
    ];
  })
  ]);
}
