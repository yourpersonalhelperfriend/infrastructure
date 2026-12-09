/**
  This module provides essential programs. Without these programs, these systems would be useless.
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
{

  imports = [
    ./deploy-target
    ./docker
    ./git
    ./man
    ./memreport
    ./micro
    ./fastfetch
    ./nix
    ./pay-respects
    ./ssh
    ./warp
  ];

}
