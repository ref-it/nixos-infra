{ config, lib, pkgs, ... }:

let
  cfg = config.profiles.desktop-gnome;

  backupUsers = lib.filterAttrs (_: user: user.backup) cfg.localUsers;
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
  ]);
}
