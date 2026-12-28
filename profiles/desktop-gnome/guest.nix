{ config, lib, pkgs, ... }:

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
# no user switching, logout after 20 minutes idle. A fixed Uni-Netz
# connection (uniStaticIPv4) is down during a guest session.

let
  cfg = config.profiles.desktop-gnome;

  guest = {
    name = "gast";
    uid = 2000;
    home = "/home/gast";
  };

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
  # The fixed Uni-Netz connection (registered address, no login) is not
  # for guests: off while one is logged in, so they need their own login.
  # "device disconnect" also keeps NetworkManager from reconnecting.
  uniLan = pkgs.writeShellScript "gast-uni-lan" ''
    export PATH=${lib.makeBinPath [ pkgs.networkmanager pkgs.gawk ]}
    for dev in $(nmcli -g DEVICE,TYPE device | awk -F: '$2 == "ethernet" { print $1 }'); do
      case $1 in
        off) nmcli device disconnect "$dev" ;;
        on) nmcli device set "$dev" autoconnect yes ;;
      esac
    done
  '';
in
{
  options.profiles.desktop-gnome = {
    guest = {
      enable = lib.mkEnableOption ''
        the guest account "gast" for public PCs: shown on the login screen,
        no password, its home is emptied at every logout. Guests can print,
        on the shared cost centre
      '';
    };
  };

  config = lib.mkIf (cfg.enable && cfg.guest.enable) {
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
      serviceConfig = {
        ExecStartPre = lib.mkIf (cfg.uniStaticIPv4 != null) "-+${uniLan} off";
        ExecStopPost = [ "+${cleanup}" ] ++ lib.optional (cfg.uniStaticIPv4 != null) "-+${uniLan} on";
      };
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
  };
}
