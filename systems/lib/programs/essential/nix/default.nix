/**
  This module provides Nix utilities.
*/
{
  lib,
  config,
  options,
  pkgs,
  inputs,
  ...
}:
{

  imports = [
    # nix package locator. required for stuff like autobahn, pay-respects, etc.
    inputs.nix-index-database.nixosModules.default
  ];

  environment.systemPackages = [
    # lsp
    pkgs.nixd
    # formatter
    pkgs.nixfmt
  ];

}
