{ config, lib, pkgs, ... }:

let
  cfg = config.profiles.desktop-gnome;

  backupUsers = lib.filterAttrs (_: user: user.backup) cfg.localUsers;
  syncUsers = lib.filterAttrs (_: user: user.nextcloudSync) cfg.localUsers;

  # Sets up the account at the first login, then runs the client. Exits with
  # an error if the setup fails (e.g. offline), systemd then tries again.
  nextcloudSync = pkgs.writeShellScript "nextcloud-sync" ''
    set -eu
    user=$(${pkgs.coreutils}/bin/id -un)
    config="''${XDG_CONFIG_HOME:-$HOME/.config}/Nextcloud/nextcloud.cfg"
    if ! ${pkgs.gnugrep}/bin/grep -qsE '^[0-9]+\\url=' "$config"; then
      # The client takes the password only as an argument, so it is briefly
      # visible in the process list during this one setup. Without
      # --background it can crash during the setup when there is no tray icon
      # (GNOME).
      ${pkgs.nextcloud-client}/bin/nextcloud --background \
        --serverurl ${lib.escapeShellArg cfg.nextcloudUrl} \
        --userid "$(< "/run/secrets/nextcloud-user-$user")" \
        --apppassword "$(< "/run/secrets/nextcloud-app-password-$user")" \
        --localdirpath "$HOME/Nextcloud" \
        --isvfsenabled 0
    fi
    exec ${pkgs.nextcloud-client}/bin/nextcloud --background
  '';
in
{
  options.profiles.desktop-gnome = {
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
        options.nextcloudSync = lib.mkEnableOption ''
          syncing `~/Nextcloud` with a Nextcloud account, set up at the first
          login. Meant for function accounts: needs the host secrets
          `nextcloud-user-<name>` and `nextcloud-app-password-<name>`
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

    nextcloudUrl = lib.mkOption {
      type = lib.types.str;
      default = "https://cloud.stura-ilmenau.de";
      description = "Nextcloud server for `localUsers.<name>.nextcloudSync`.";
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [ {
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

  (lib.mkIf (syncUsers != { }) {
    sops.secrets = lib.concatMapAttrs (name: _: {
      "nextcloud-user-${name}".owner = name;
      "nextcloud-app-password-${name}".owner = name;
    }) syncUsers;

    systemd.user.services.nextcloud-sync = {
      description = "Nextcloud client";
      wantedBy = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      # "|": any of these accounts, not the others (guest, admins).
      unitConfig.ConditionUser = map (name: "|${name}") (lib.attrNames syncUsers);
      # The session's PATH instead of a minimal one: the client opens files
      # and the browser.
      environment.PATH = lib.mkForce null;
      serviceConfig = {
        ExecStart = nextcloudSync;
        # Not after quitting the client by hand (exit code 0).
        Restart = "on-failure";
        RestartSec = 60;
      };
    };
  })
  ]);
}
