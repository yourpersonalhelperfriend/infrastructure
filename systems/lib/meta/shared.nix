/**
  This module provides the minimal shared configuration between all entrypoints, including
  NixOS, home-manager, nix-darwin, and others.

  It should be imported into all entrypoint meta modules, but not any other modules.
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
{

  options = {

    # my username. used for users.nix, home-manager username, and potentially more.
    tr.username = lib.mkOption {
      type = lib.types.str;
    };

    # my ssh public key
    tr.pubkey = lib.mkOption {
      type = lib.types.str;
    };

    # home directory option used by home-manager. must be shared so non-home-manager stuff
    # knows where my home is, too.
    tr.homedir = lib.mkOption {
      type = lib.types.str;
    };

    # the root of this config. necessary for filesystem/oos.nix to work
    tr.configdir = lib.mkOption {
      type = lib.types.str;
    };

  };

  config = {

    # the options defined here are set here, too. this is because they cannot be set anywhere else, otherwise either
    # home-manager or nixos wouldn't be able to access them.
    tr.username = "thomas";
    tr.pubkey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILLOEd7VP8vKTd/dYWgu7gg4jKURupUw5TdwUMTs83bJ me@thomasricci.dev";
    tr.homedir = "/home/thomas";
    tr.configdir = "/config";

  };

}
