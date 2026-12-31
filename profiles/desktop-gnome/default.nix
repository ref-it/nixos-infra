{ config, lib, pkgs, ... }:

# GNOME desktop for laptops and PCs (base.role = "client"). Local accounts
# (localUsers) and the guest account (guest.enable) can be combined.
# Defaults for all users are set via dconf
# (programs.dconf.profiles), keys listed in `locks` can't be changed by users.
# Further parts: apps.nix, fonts.nix, printing.nix, users.nix (local
# accounts and their backup), guest.nix, uni-network.nix.

let
  cfg = config.profiles.desktop-gnome;

  plymouthTheme = pkgs.runCommand "stura-boot-plymouth-theme" { } ''
    dir=$out/share/plymouth/themes/stura-boot
    mkdir -p $dir
    cp ${./plymouth}/* $dir/
    cp ${./wallpaper.png} $dir/wallpaper.png
    cat > $dir/stura-boot.plymouth <<EOF
    [Plymouth Theme]
    Name=StuRa Boot
    Description=StuRa TU Ilmenau boot splash
    ModuleName=script

    [script]
    ImageDir=$dir
    ScriptFile=$dir/stura-boot.script
    EOF
  '';

  # dconf settings for every account (the guest gets them too).
  commonDconf = {
    settings = {
      "org/gnome/desktop/input-sources".sources = [
        (lib.gvariant.mkTuple [ "xkb" "de" ])
      ];
      "org/gnome/desktop/interface" = {
        clock-format = "24h";
        accent-color = "blue";
        color-scheme = "default";
      };
      # Updates come from this repo (system.autoUpgrade), not GNOME Software.
      "org/gnome/software" = {
        download-updates = false;
        allow-updates = false;
      };
      "org/gnome/desktop/background" = {
        picture-uri = "file://${./wallpaper.png}";
        picture-uri-dark = "file://${./wallpaper.png}";
        picture-options = "zoom";
        primary-color = "#1f1f22";
      };
      "org/gnome/desktop/screensaver" = {
        lock-enabled = true;
        picture-uri = "file://${./wallpaper.png}";
        picture-options = "zoom";
        primary-color = "#1f1f22";
      };
      "org/gnome/shell" = {
        favorite-apps = [
          "org.gnome.Nautilus.desktop"
          "firefox.desktop"
          "thunderbird.desktop"
          "startcenter.desktop"
          "texstudio.desktop"
          "net.trowell.typesetter.desktop"
          "code.desktop"
          "org.keepassxc.KeePassXC.desktop"
          "element-desktop.desktop"
          "org.telegram.desktop.desktop"
          "signal.desktop"
        ];
        disable-user-extensions = true;
      };
      "org/gnome/desktop/media-handling".autorun-never = true;
      "org/gnome/system/location".enabled = false;
    };
    locks = [
      "/org/gnome/software/download-updates"
      "/org/gnome/software/allow-updates"
      "/org/gnome/desktop/interface/accent-color"
      "/org/gnome/desktop/interface/color-scheme"
      "/org/gnome/desktop/screensaver/lock-enabled"
      "/org/gnome/desktop/background/picture-uri"
      "/org/gnome/desktop/background/picture-uri-dark"
      "/org/gnome/desktop/background/picture-options"
      "/org/gnome/desktop/background/primary-color"
      "/org/gnome/desktop/screensaver/picture-uri"
      "/org/gnome/desktop/screensaver/picture-options"
      "/org/gnome/desktop/screensaver/primary-color"
      "/org/gnome/shell/favorite-apps"
      "/org/gnome/shell/disable-user-extensions"
      "/org/gnome/desktop/media-handling/autorun-never"
      "/org/gnome/system/location/enabled"
    ];
  };
in
{
  imports = [
    ./apps.nix
    ./fonts.nix
    ./guest.nix
    ./printing.nix
    ./uni-network.nix
    ./users.nix
  ];

  options.profiles.desktop-gnome = {
    enable = lib.mkEnableOption "the GNOME desktop for laptops and PCs";

    sshAllowedNetworks = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "141.24.0.0/16" "2001:638:904::/48" "10.170.20.0/24" ];
      description = ''
        Networks (CIDR) SSH is reachable from: the university's (TU Ilmenau)
        and the StuRa servers'. Laptops are used in other networks as well.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [{
      assertion = config.base.role != "server";
      message = "profiles.desktop-gnome is meant for base.role = \"client\".";
    }];

    # SSDs from 120 GB, the system is ~23 GiB and a big nixpkgs update briefly
    # needs it twice: keep old generations shorter than on servers (14 days),
    # few boot entries (the ESP is small). Free space below 2 GiB triggers a
    # GC anyway (nix.extraOptions in common/).
    nix.gc.options = lib.mkForce "--delete-older-than 7d";
    boot.loader.systemd-boot.configurationLimit = lib.mkDefault 5;
    zramSwap.enable = true;
    # Only admins may use the Nix daemon: whatever a guest fetched would stay
    # in the store.
    nix.settings.allowed-users = [ "@wheel" ];

    services.openssh.openFirewall = false;
    networking.firewall.extraInputRules = let
      v4 = lib.filter (n: !lib.hasInfix ":" n) cfg.sshAllowedNetworks;
      v6 = lib.filter (lib.hasInfix ":") cfg.sshAllowedNetworks;
      ports = lib.concatMapStringsSep ", " toString config.services.openssh.ports;
    in lib.optionalString (v4 != [ ]) ''
      ip saddr { ${lib.concatStringsSep ", " v4} } tcp dport { ${ports} } accept
    '' + lib.optionalString (v6 != [ ]) ''
      ip6 saddr { ${lib.concatStringsSep ", " v6} } tcp dport { ${ports} } accept
    '';

    # Activating an update in a running GNOME session can crash apps: take it
    # on the next boot.
    system.autoUpgrade.operation = "boot";

    # Boot menu only while holding a key (space)
    boot.loader.timeout = 0;
    # GPU firmware (amdgpu needs it for Ryzen graphics), Wi-Fi/Bluetooth
    # firmware; the hardware-configuration.nix then also enables the CPU
    # microcode updates of the right vendor.
    hardware.enableRedistributableFirmware = true;
    # Intel only; on AMD Ryzen amd-pstate with power-profiles-daemon (GNOME)
    # does the job.
    services.thermald.enable = config.hardware.cpu.intel.updateMicrocode;

    boot.plymouth = {
      enable = true;
      theme = "stura-boot";
      themePackages = [ plymouthTheme ];
    };
    boot.consoleLogLevel = 3;
    boot.kernelParams = [ "quiet" "udev.log_level=3" "systemd.show_status=auto" ];

    i18n.defaultLocale = "de_DE.UTF-8";
    services.xserver.xkb.layout = "de";

    networking.networkmanager.enable = true;

    services.displayManager.gdm.enable = true;
    # Shown 48 px high below the user list, instead of the NixOS logo.
    programs.dconf.profiles.gdm.databases = lib.mkBefore [{
      settings."org/gnome/login-screen".logo = "${pkgs.runCommand "stura-gdm-logo.png" {
        nativeBuildInputs = [ pkgs.librsvg ];
      } "rsvg-convert -h 144 ${./stura-logo.svg} -o $out"}";
    }];
    services.desktopManager.gnome.enable = true;
    # Accounts come from this repo; and a fresh guest home would get it at
    # every login.
    services.gnome.gnome-initial-setup.enable = false;
    environment.gnome.excludePackages = with pkgs; [
      gnome-tour
      epiphany
      geary
    ];

    services.pipewire = {
      enable = true;
      pulse.enable = true;
    };
    # Pairings are stored system-wide, not for public PCs.
    hardware.bluetooth.enable = !cfg.guest.enable;
    services.fwupd.enable = true;

    programs.dconf.profiles.user.databases = [ commonDconf ];
  };
}
