{ config, lib, pkgs, ... }:

# GNOME desktop for laptops and PCs (base.role = "client"). Local accounts
# (localUsers) and the guest account (guest.enable) can be combined.
# Defaults for all users are set via dconf
# (programs.dconf.profiles), keys listed in `locks` can't be changed by users.
#
# Guest account: guest.enable adds the account "gast" (no password) to the
# login screen; clicking it logs in without a prompt. Nothing a guest
# does may outlast the session, so at logout (and at boot) gast-cleanup
#   - empties its home (a tmpfs) and removes its files in /tmp, /var/tmp and
#     /dev/shm, after its leftover processes were killed (logind),
#   - resets what it could change about its account (password via passwd,
#     name via chfn, AccountsService data such as language and avatar).
# What would be stored system-wide is denied to it (polkit): network
# connections (incl. Wi-Fi passwords), time zone, locale, hostname, printer
# administration, colour profiles, firmware. Bluetooth is off (pairings are
# system-wide), the journal is kept in RAM only, CUPS keeps no job history.
# For the guest only: no screen lock (its empty password would unlock it),
# no user switching, logout after 20 minutes idle.
#
# Printing: Kyocera printers with Kyocera's driver (pkgs/cups-kyodialog) for
# job accounting. The cost centre (Kostenstelle, the same on every laptop) is
# the sops secret "kyocera-kostenstelle" in profiles/desktop-gnome/secrets.yaml
# (just the number, up to 8 digits; never in this public repo).
# kyocera-kostenstelle.service sets it as the default of every Kyocera
# queue (lpadmin -o KmManagment-default=Custom.<number>), so all jobs carry it.

let
  cfg = config.profiles.desktop-gnome;

  kyodialog = pkgs.callPackage ../../pkgs/cups-kyodialog/package.nix { };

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

  kyoceraNames = lib.attrNames cfg.kyoceraPrinters;

  backupUsers = lib.filterAttrs (_: user: user.backup) cfg.localUsers;

  guest = {
    name = "gast";
    uid = 2000;
    home = "/home/gast";
  };

  # dconf settings for every account (the guest gets them too).
  commonDconf = {
    settings = {
      "org/gnome/desktop/input-sources".sources = [
        (lib.gvariant.mkTuple [ "xkb" "de" ])
      ];
      "org/gnome/desktop/interface".clock-format = "24h";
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
      "/org/gnome/desktop/screensaver/lock-enabled"
      "/org/gnome/desktop/background/picture-uri"
      "/org/gnome/desktop/background/picture-uri-dark"
      "/org/gnome/desktop/background/picture-options"
      "/org/gnome/desktop/background/primary-color"
      "/org/gnome/desktop/screensaver/picture-uri"
      "/org/gnome/desktop/screensaver/picture-options"
      "/org/gnome/desktop/screensaver/primary-color"
      "/org/gnome/shell/disable-user-extensions"
      "/org/gnome/desktop/media-handling/autorun-never"
      "/org/gnome/system/location/enabled"
    ];
  };
in
{
  options.profiles.desktop-gnome = {
    enable = lib.mkEnableOption "the GNOME desktop for laptops and PCs";

    localUsers = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options.description = lib.mkOption {
          type = lib.types.str;
          description = "Full name shown on the login screen.";
        };
        options.backup = lib.mkEnableOption ''
          a daily borg backup of the home directory to the Storage Box
          (repository `home-<name>`). Needs the host secrets `borg-ssh-config`
          and `borg-passphrase`, see common/backup.nix
        '';
      });
      default = { };
      example = { konsul.description = "Konsul"; };
      description = ''
        Local accounts of this machine (e.g. a function account like the
        Konsul's), not admins. The initial password is the sops secret
        `local-user-<name>` in the host's secrets.yaml (a hash from
        `mkpasswd`); it is only used when the account is created, after that
        the password is changed on the machine (`passwd <name>`).
      '';
    };

    sshAllowedNetworks = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "141.24.0.0/16" "2001:638:904::/48" "10.170.20.0/24" ];
      description = ''
        Networks (CIDR) SSH is reachable from: the university's (TU Ilmenau)
        and the StuRa servers'. Laptops are used in other networks as well.
      '';
    };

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

    guest = {
      enable = lib.mkEnableOption ''
        the guest account "gast" for public PCs: shown on the login screen,
        no password, its home is emptied at every logout. Guests can print,
        on the shared cost centre
      '';
    };

    kyoceraPrinters = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options = {
          model = lib.mkOption {
            type = lib.types.enum [ "TASKalfa_3554ci" "ECOSYS_M6635cidn" ];
            description = "Printer model (its PPD from Kyocera's driver).";
          };
          uri = lib.mkOption {
            type = lib.types.str;
            example = "ipp://drucker.example.org/ipp/print";
            description = "CUPS device URI of the printer.";
          };
          description = lib.mkOption {
            type = lib.types.str;
            default = "";
            description = "Name shown in the print dialog.";
          };
          location = lib.mkOption {
            type = lib.types.str;
            default = "";
            description = "Where the printer stands.";
          };
        };
      });
      # Raw port 9100 (on by default on Kyocera); each is only reachable from
      # its own network.
      default = {
        A-Keller = {
          model = "TASKalfa_3554ci";
          uri = "socket://141.24.44.132:9100";
          description = "A-Keller (TASKalfa 3554ci)";
          location = "A-Keller, aus dem FeM-Netz";
        };
        H1521 = {
          model = "ECOSYS_M6635cidn";
          uri = "socket://172.21.201.3:9100";
          description = "H 1521 (ECOSYS M6635cidn)";
          location = "H 1521, aus dem Uni-Netz";
        };
      };
      description = ''
        Kyocera printers set up in CUPS, by CUPS queue name (no spaces).
        Jobs carry the cost centre from the sops secret
        `kyocera-kostenstelle`.
      '';
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [ {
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

    programs.firefox = {
      enable = true;
      # Enterprise policies (about:policies). Firefox fetches the extension
      # from addons.mozilla.org and keeps it updated; users can't remove it.
      policies.ExtensionSettings."uBlock0@raymondhill.net" = {
        install_url = "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi";
        installation_mode = "force_installed";
        private_browsing = true;
      };
      policies.ExtensionSettings."keepassxc-browser@keepassxc.org" = {
        install_url = "https://addons.mozilla.org/firefox/downloads/latest/keepassxc-browser/latest.xpi";
        installation_mode = "force_installed";
      };
      nativeMessagingHosts.packages = [ pkgs.keepassxc ];
      policies.Homepage = {
        URL = "https://hub.stura-ilmenau.de/p/1";
        StartPage = "homepage";
      };
      policies.Preferences = {
        "browser.tabs.closeWindowWithLastTab" = {
          Value = false;
          Status = "default";
        };
        "browser.contentblocking.category" = {
          Value = "strict";
          Status = "default";
        };
      };
      # Passwords belong in KeePassXC
      policies.PasswordManagerEnabled = false;
      policies.OfferToSaveLogins = false;
      policies.HttpsOnlyMode = "force_enabled";
      policies.DisableTelemetry = true;
      policies.DisableFirefoxStudies = true;
    };
    # VLC brings its codecs (ffmpeg, libdvdcss, libbluray, ...); GNOME's
    # players have gst-libav and the good/bad/ugly plugins already.
    environment.systemPackages = with pkgs; [
      # Office and writing
      libreoffice
      # Spell checking and hyphenation (LibreOffice, Thunderbird, Scribus)
      hunspellDicts.de_DE
      hunspellDicts.en_US
      hunspellDicts.en_GB-ise
      hyphenDicts.de_DE
      hyphenDicts.en_US
      jabref
      # Not zotero: nixpkgs builds it on Firefox ESR 140, end-of-life since
      # 2026-10-13 and marked insecure. Add it once it moves to a supported
      # ESR.
      texliveFull
      texstudio
      scribus
      # PDF: merge, split, rotate pages; annotate, fill in, sign
      pdfarranger
      xournalpp
      # Graphics, audio, video
      gimp
      inkscape
      krita
      audacity
      kdePackages.kdenlive
      obs-studio
      vlc
      # Communication
      thunderbird
      element-desktop
      telegram-desktop
      signal-desktop
      # Tools
      nextcloud-client
      filezilla
      keepassxc
      vscode
    ];

    # Free fonts: a broad but curated selection (all of google-fonts would
    # bury the font menus under ~1500 families). fonts.enableDefaultPackages
    # adds DejaVu, Liberation, FreeFont, Noto Emoji etc.
    fonts.enableDefaultPackages = true;
    fonts.packages = with pkgs; [
      adwaita-fonts
      aileron
      alegreya
      alegreya-sans
      andika
      atkinson-hyperlegible-next
      b612
      barlow
      bricolage-grotesque
      cabin
      caladea
      cantarell-fonts
      carlito
      cascadia-code
      comic-neue
      cormorant
      courier-prime
      crimson-pro
      dm-sans
      eb-garamond
      figtree
      fira-code
      fira-mono
      fira-sans
      font-awesome
      fraunces
      gelasio
      gentium
      hack-font
      hanken-grotesk
      ibm-plex
      inconsolata
      inter
      jetbrains-mono
      junicode
      karla
      lato
      league-of-moveable-type
      lexend
      liberation-sans-narrow
      liberation_ttf
      libertine
      libertinus
      libre-baskerville
      libre-franklin
      lora
      material-symbols
      merriweather
      merriweather-sans
      montserrat
      noto-fonts
      noto-fonts-cjk-sans
      noto-fonts-color-emoji
      nunito
      nunito-sans
      open-dyslexic
      open-sans
      oswald
      overpass
      oxygenfonts
      paratype-pt-mono
      paratype-pt-sans
      paratype-pt-serif
      plus-jakarta-sans
      poppins
      public-sans
      quicksand
      raleway
      redhat-official-fonts
      roboto
      roboto-mono
      roboto-serif
      roboto-slab
      route159
      rubik
      source-code-pro
      source-sans
      source-sans-pro
      source-serif
      source-serif-pro
      spectral
      stix-two
      tex-gyre.adventor
      tex-gyre.bonum
      tex-gyre.cursor
      tex-gyre.heros
      tex-gyre.pagella
      tex-gyre.schola
      tex-gyre.termes
      ubuntu-sans
      ubuntu-sans-mono
      vollkorn
      work-sans
      xits-math
      zilla-slab
    ];

    programs.dconf.profiles.user.databases = [ commonDconf ];


    services.printing = {
      enable = true;
      drivers = [ kyodialog ];
      # The printers are fixed (ensurePrinters), no auto-added network queues
      browsed.enable = false;
    };
    hardware.printers.ensurePrinters = lib.mapAttrsToList (name: printer: {
      inherit name;
      inherit (printer) description location;
      deviceUri = printer.uri;
      model = "Kyocera/Kyocera_${printer.model}.ppd";
      ppdOptions.PageSize = "A4";
    }) cfg.kyoceraPrinters;

    sops.secrets."kyocera-kostenstelle" = lib.mkIf (cfg.kyoceraPrinters != { }) {
      sopsFile = ./secrets.yaml;
      owner = "root";
      group = "root";
      mode = "0400";
      restartUnits = [ "kyocera-kostenstelle.service" ];
    };

    # cups.service creates the queues in its postStart (ensurePrinters); run
    # after it, again whenever it (re)starts.
    systemd.services.kyocera-kostenstelle = lib.mkIf (cfg.kyoceraPrinters != { }) {
      description = "Set the cost centre of the Kyocera printers";
      wantedBy = [ "multi-user.target" "cups.service" ];
      after = [ "cups.service" ];
      requires = [ "cups.service" ];
      partOf = [ "cups.service" ];
      path = [ config.services.printing.package ];
      serviceConfig = {
        Type = "oneshot";
        LoadCredential = "kostenstelle:${config.sops.secrets."kyocera-kostenstelle".path}";
      };
      script = ''
        number=$(tr -d '[:space:]' < "$CREDENTIALS_DIRECTORY/kostenstelle")
        if ! [[ $number =~ ^[0-9]{1,8}$ ]]; then
          echo "kyocera-kostenstelle: expected up to 8 digits" >&2
          exit 1
        fi
        for printer in ${lib.escapeShellArgs kyoceraNames}; do
          lpadmin -p "$printer" -o "KmManagment-default=Custom.$number"
        done
      '';
    };
  }

  {
    users.users = lib.mapAttrs (name: user: {
      isNormalUser = true;
      inherit (user) description;
      hashedPasswordFile = config.sops.secrets."local-user-${name}".path;
    }) cfg.localUsers;

    sops.secrets = lib.mapAttrs' (name: _: lib.nameValuePair "local-user-${name}" {
      # Decrypted before the users are created.
      neededForUsers = true;
    }) cfg.localUsers;
  }

  (lib.mkIf (cfg.uniStaticIPv4 != null) {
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
    };
    base.primaryIP = lib.mkDefault (lib.head (lib.splitString "/" cfg.uniStaticIPv4.address));
  })

  (lib.mkIf (backupUsers != { }) {
    services.borgbackup.jobs = lib.mapAttrs' (name: _: lib.nameValuePair "home-${name}" {
      user = "root";
      group = "root";
      repo = "ssh://backup:23/./home-${name}";
      paths = [ config.users.users.${name}.home ];
      exclude = map (p: "${config.users.users.${name}.home}/${p}") [
        ".cache"
        ".local/share/Trash"
        ".var/app/*/cache"
      ];
      doInit = true;
      startAt = "*-*-* 12:30:00";
      # Laptops are often off at that time: run at the next start instead.
      persistentTimer = true;
      inhibitsSleep = true;
      encryption.mode = "repokey-blake2";
      encryption.passCommand = "cat ${config.sops.secrets."borg-passphrase".path}";
      compression = "auto,zstd";
      prune.keep = {
        daily = 7;
        weekly = 4;
        monthly = 6;
      };
      dateFormat = "+%Y-%m-%d";
      archiveBaseName = "backup";
    }) backupUsers;

    # Without network (or outside reach of the Storage Box) the job is
    # skipped, not failed; the timer tries again the next day.
    systemd.services = lib.mapAttrs' (name: _: lib.nameValuePair "borgbackup-job-home-${name}" {
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      serviceConfig.ExecCondition = pkgs.writeShellScript "backup-reachable" ''
        host=$(${pkgs.openssh}/bin/ssh -G backup | ${pkgs.gawk}/bin/awk '$1 == "hostname" { print $2 }')
        ${pkgs.coreutils}/bin/timeout 15 ${pkgs.bash}/bin/bash -c "exec 3<>/dev/tcp/$host/23"
      '';
    }) backupUsers;

    sops.secrets."borg-passphrase".mode = "0400";

    base.backupMail.enable = false;
  })

  (lib.mkIf cfg.guest.enable (let
    cleanup = pkgs.writeShellScript "gast-cleanup" ''
      set -u
      export PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.findutils pkgs.util-linux pkgs.shadow ]}

      if mountpoint -q ${guest.home}; then
        find ${guest.home} -mindepth 1 -delete
      fi
      find /tmp /var/tmp /dev/shm -xdev -mindepth 1 -depth -user ${guest.name} -delete || true

      # Back to the declared account: empty password, name "Gast".
      usermod -p "" -c Gast ${guest.name}
      rm -f /var/lib/AccountsService/users/${guest.name} /var/lib/AccountsService/icons/${guest.name}
    '';
  in {
    users.users.${guest.name} = {
      isNormalUser = true;
      inherit (guest) uid home;
      description = "Gast";
      # No password: the login screen logs it in without asking (NixOS'
      # login PAM stack, which gdm-password uses, allows empty passwords).
      hashedPassword = "";
    };

    fileSystems.${guest.home} = {
      device = "tmpfs";
      fsType = "tmpfs";
      options = [
        "mode=0700"
        "uid=${toString guest.uid}"
        "gid=${toString config.ids.gids.users}"
        "size=25%"
        "nosuid"
        "nodev"
      ];
    };
    boot.tmp.useTmpfs = true;

    # Kill whatever the guest leaves running and stop its user manager right
    # away, so the cleanup runs before the next guest logs in.
    services.logind.settings.Login = {
      KillUserProcesses = true;
      KillOnlyUsers = guest.name;
      UserStopDelaySec = 0;
    };

    systemd.services."user@${toString guest.uid}" = {
      overrideStrategy = "asDropin";
      serviceConfig.ExecStopPost = "+${cleanup}";
    };
    # Also at boot (power cut, crash): before the login screen starts.
    systemd.services.gast-cleanup = {
      description = "Remove what the guest left behind";
      wantedBy = [ "multi-user.target" ];
      before = [ "display-manager.service" ];
      after = [ "local-fs.target" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = cleanup;
      };
    };

    security.polkit.extraConfig = ''
      // Public PC: the guest may not change anything that is stored
      // system-wide.
      polkit.addRule(function(action, subject) {
        if (subject.user != "${guest.name}") return polkit.Result.NOT_HANDLED;
        var denied = [
          "org.freedesktop.NetworkManager.",
          "org.freedesktop.timedate1.",
          "org.freedesktop.locale1.",
          "org.freedesktop.hostname1.",
          "org.freedesktop.accounts.",
          "org.freedesktop.color-manager.",
          "org.freedesktop.fwupd.",
          "org.opensuse.cupspkhelper.mechanism.",
        ];
        for (var i = 0; i < denied.length; i++) {
          if (action.id.indexOf(denied[i]) == 0) return polkit.Result.NO;
        }
        return polkit.Result.NOT_HANDLED;
      });
    '';

    # Only for the guest: dconf reads /run/dconf/user/<uid> before anything
    # else, and the guest can't change it. Its profile is the one of all
    # users plus this database; a lock in the later database wins.
    programs.dconf.profiles.${guest.name}.databases = config.programs.dconf.profiles.user.databases ++ [ {
      settings = {
        # An empty password would unlock it anyway.
        "org/gnome/desktop/screensaver".lock-enabled = false;
        "org/gnome/desktop/lockdown" = {
          disable-user-switching = true;
          user-administration-disabled = true;
        };
        # Log out an idle guest (GNOME warns before), never suspend
        "org/gnome/settings-daemon/plugins/power" = {
          sleep-inactive-ac-type = "logout";
          sleep-inactive-ac-timeout = lib.gvariant.mkInt32 1200;
        };
      };
      locks = [
        "/org/gnome/desktop/screensaver/lock-enabled"
        "/org/gnome/desktop/lockdown/disable-user-switching"
        "/org/gnome/desktop/lockdown/user-administration-disabled"
        "/org/gnome/settings-daemon/plugins/power/sleep-inactive-ac-type"
        "/org/gnome/settings-daemon/plugins/power/sleep-inactive-ac-timeout"
      ];
    } ];
    systemd.tmpfiles.settings."10-dconf-guest"."/run/dconf/user/${toString guest.uid}"."L+".argument =
      "/etc/dconf/profile/${guest.name}";

    services.journald.settings.Journal.Storage = "volatile";
    services.printing.extraConf = ''
      PreserveJobHistory No
    '';
  }))
  ]);
}
