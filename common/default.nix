{ config, lib, pkgs, inputs, ... }:

{
  imports = [
    inputs.sops.nixosModules.sops
    inputs.calendar.nixosModules.default

    ./base-options.nix
    ./anubis.nix
    ./crowdsec.nix
    ./backup.nix
    ./users.nix

    ../profiles
  ];

  config = lib.mkMerge [
  {
    networking.nftables.enable = true;
    networking.firewall.enable = true;
    networking.firewall.allowPing = true;
    networking.firewall.rejectPackets = true;

    deployment.targetUser = null;

    networking.domain = "infra.stura-ilmenau.de";

    time.timeZone = "Europe/Berlin";

    i18n.defaultLocale = lib.mkDefault "en_US.UTF-8";
    console = {
      font = "Lat2-Terminus16";
      keyMap = "de-latin1";
    };

    security.sudo.wheelNeedsPassword = false;

    system.autoUpgrade = {
      enable = true;
      flake = "github:ref-it/nixos-infra";
      dates = "01:00";
      randomizedDelaySec = "30min";
    };

    environment.systemPackages = with pkgs; [
      htop
      tmux
      wget
      vim
      screen
    ];

    programs.mtr.enable = true;

    services.openssh = {
      enable = true;
      settings = {
        PermitRootLogin = lib.mkDefault "no";
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
      };
    };

    nix.settings = {
      trusted-users = [ "@wheel" ];
      auto-optimise-store = true;
      experimental-features = [ "nix-command" "flakes" ];
    };
    nix.gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 14d";
    };
    nix.extraOptions = ''
      min-free = ${toString (2 * 1024 * 1024 * 1024)}
      max-free = ${toString (5 * 1024 * 1024 * 1024)}
    '';

    services.journald.settings.Journal.SystemMaxUse = "1G";

    # Pin current nixpkgs channel and flake registry to the nixpkgs version
    # the host got build with
    nix.nixPath = lib.mkForce [ "nixpkgs=${lib.cleanSource pkgs.path}" ];
    nix.registry = lib.mkForce {
      "nixpkgs" = {
        from = {
          type = "indirect";
          id = "nixpkgs";
        };
        to = {
          type = "path";
          path = lib.cleanSource pkgs.path;
        };
        exact = true;
      };
    };

    services.nginx = {
      enableReload = true;
      recommendedGzipSettings = true;
      recommendedOptimisation = true;
      recommendedProxySettings = true;
      recommendedTlsSettings = true;
    };

    security.acme = {
      acceptTerms = true;
      defaults.email = "it@stura-ilmenau.de";
    };
  }

  (lib.mkIf (config.base.role == "server") {
    boot.tmp.useTmpfs = true;

    networking.useDHCP = false;
    networking.dhcpcd.enable = false;
    networking.nameservers = [
      "2001:638:904:ffcc::3"
      "2001:638:904:ffcc::4"
    ];

    deployment.targetHost = config.base.primaryIP;

    system.autoUpgrade = {
      allowReboot = true;
      rebootWindow = {
        lower = "00:30";
        upper = "02:30";
      };
    };

    services.qemuGuest.enable = true;
  })

  (lib.mkIf (config.base.role != "server") {
    # Laptops and desktops: deployed on the machine itself (colmena
    # apply-local), via SSH too if they have a fixed primaryIP. Otherwise
    # they pull the nightly upgrade (when they're on) and never reboot.
    deployment.targetHost = config.base.primaryIP;
    deployment.allowLocalDeployment = true;
  })
  ];
}
