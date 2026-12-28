{ config, lib, pkgs, ... }:

# Printing: Kyocera printers with Kyocera's driver (pkgs/cups-kyodialog) for
# job accounting. The cost centre (Kostenstelle, the same on every laptop) is
# the sops secret "kyocera-kostenstelle" in profiles/desktop-gnome/secrets.yaml
# (just the number, up to 8 digits; never in this public repo).
# kyocera-kostenstelle.service sets it as the default of every Kyocera
# queue (lpadmin -o KmManagment-default=Custom.<number>), so all jobs carry it.

let
  cfg = config.profiles.desktop-gnome;

  kyodialog = pkgs.callPackage ../../pkgs/cups-kyodialog/package.nix { };

  kyoceraNames = lib.attrNames cfg.kyoceraPrinters;
in
{
  options.profiles.desktop-gnome = {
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

  config = lib.mkIf cfg.enable {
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
  };
}
