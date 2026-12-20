{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";

    sops.url = "github:Mic92/sops-nix";
    sops.inputs.nixpkgs.follows = "nixpkgs";
    colmena.url = "github:zhaofengli/colmena";
    colmena.inputs.nixpkgs.follows = "nixpkgs";

    calendar.url = "github:ref-it/calendar";
    calendar.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { self, nixpkgs, colmena, sops, ... }@inputs: let
    forAllSystems = nixpkgs.lib.genAttrs [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
  in {

    colmena = import ./hive.nix inputs;
    colmenaHive = colmena.lib.makeHive self.outputs.colmena;
    nixosConfigurations = (self.outputs.colmenaHive).nodes;

    devShells = forAllSystems (system: let
      pkgs = nixpkgs.legacyPackages.${system};
    in {
      default = pkgs.mkShell {
        name = "stura-nixfiles-shell";
        buildInputs = [
          pkgs.sops
          colmena.packages.${system}.colmena
          pkgs.ssh-to-age
          # update-oci-images.sh
          pkgs.jq
          pkgs.skopeo
          pkgs.nix-prefetch-docker
        ];
      };
    });
  };
}
