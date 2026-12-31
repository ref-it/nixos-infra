inputs:

{
  meta = {
    description = "StuRa Ilmenau nixfiles";

    nixpkgs = import inputs.nixpkgs {
      system = "x86_64-linux";
      # Unfree, only these (laptops and desktops, profiles/desktop-gnome):
      # Kyocera's print driver and Visual Studio Code.
      config.allowUnfreePredicate = pkg: builtins.elem (inputs.nixpkgs.lib.getName pkg) [
        "cups-kyodialog"
        "vscode"
      ];
      overlays = [
        (final: prev: let
          unstable = import inputs.nixpkgs-unstable { inherit (prev.stdenv.hostPlatform) system; };
        in { inherit (unstable) pretix; })
      ];
    };

    specialArgs = { inherit inputs; };
  };

  defaults = ./common;

  # Hosts (Server)
  # asterix = ./hosts/server/asterix;
  automatix = ./hosts/server/automatix;
  grautvornix = ./hosts/server/grautvornix;
  griesgramix = ./hosts/server/griesgramix;
  gutemine = ./hosts/server/gutemine;
  idefix = ./hosts/server/idefix;
  majestix = ./hosts/server/majestix;
  miraculix = ./hosts/server/miraculix;
  obelix = ./hosts/server/obelix;
  rohrpostix = ./hosts/server/rohrpostix;
  troubadix = ./hosts/server/troubadix;

  # Hosts (Desktop)
  # luchs = ./hosts/desktop/luchs;
  # igel = ./hosts/desktop/igel;
  pirol = ./hosts/desktop/pirol;
}
