{ config, lib, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
  ];

  config = {
    system.stateVersion = "26.11";

    services.postgresql.package = pkgs.postgresql_18;

    boot.loader.systemd-boot.enable = true;
    boot.loader.efi.canTouchEfiVariables = true;

    networking.hostName = "grautvornix";

    base.primaryIP = "2001:638:904:ffd0::25";

    systemd.network = {
      enable = true;
      networks = {
        "40-ens18" = {
          name = "ens18";
          networkConfig = {
            IPv6AcceptRA = false;
          };
          address = [
            "2001:638:904:ffd0::25/64"
          ];
          gateway = [
            "2001:638:904:ffd0::1"
          ];
        };
        "50-ens19" = {
          name = "ens19";
          networkConfig = {
            IPv6AcceptRA = false;
          };
          address = [
            "10.170.20.112/24"
          ];
          gateway = [
            "10.170.20.1"
          ];
        };
      };
    };

    sops.defaultSopsFile = ./secrets.yaml;

    profiles.pretix = {
      enable = true;
      fqdn = "tickets.stura-ilmenau.de";
      oidc = {
        enable = true;
        settings = {
          title = "StuRa-Account";
          issuer = "https://irma.stura-ilmenau.de/stura";
          authorization_endpoint = "https://irma.stura-ilmenau.de/stura/oauth/authorize";
          token_endpoint = "https://irma.stura-ilmenau.de/stura/oauth/token";
          userinfo_endpoint = "https://irma.stura-ilmenau.de/stura/oauth/userinfo";
          end_session_endpoint = "https://irma.stura-ilmenau.de/stura/oauth/end-session";
          jwks_uri = "https://irma.stura-ilmenau.de/stura/oauth/jwks";
          client_id = "pretix";
          scopes = "openid,email,profile,groups";
        };
        organizers = let
          finanzen = {
            groups = [ "ref-finanzen" ];
            eventPermissions = [
              "event.orders:read"
              "event.orders:write"
              "event.settings.payment:write"
            ];
            organizerPermissions = [ ];
          };
        in {
          erstiwoche = {
            name = "ErstiWoche";
            teams.Administratoren.groups = [ "ref-erstiwoche" ];
            teams.Finanzen = finanzen;
          };
          fsr-ia = {
            name = "FSR IA";
            teams.Administratoren.groups = [ "fsr-ia" ];
            teams.Finanzen = finanzen;
          };
          kultur = {
            name = "Referat Kultur";
            teams.Administratoren.groups = [ "ref-ehrenamt-kultur" ];
            teams.Finanzen = finanzen;
          };
          stadt = {
            name = "Referat Stadt";
            teams.Administratoren.groups = [ "ref-stadt-mobilitaet" ];
            teams.Finanzen = finanzen;
          };
        };
      };
    };
  };
}
