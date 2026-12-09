/**
  This module provides the minimal configuration required for
  home-manager to function on a system using this configuration.
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
{

  # import shared defs
  imports = [
    ./shared.nix
  ];

  # Let home-manager know who this configuration is for.
  home.username = config.tr.username;
  home.homeDirectory = config.tr.homedir;

  # This value determines the home Manager release that your
  # configuration is compatible with. This helps avoid breakage
  # when a new home Manager release introduces backwards
  # incompatible changes.
  #
  # You can update home Manager without changing this value. See
  # the home Manager release notes for a list of state version
  # changes in each release.
  home.stateVersion = "24.11";

  # Let home Manager install and manage itself.
  programs.home-manager.enable = true;

}
