{ config, lib, pkgs, ... }:

{
  options.base = {
    primaryIP = lib.mkOption {
      type = lib.types.str;
      description = ''
        Primary IP used for deployment of this host.
      '';
    };
  };
}
