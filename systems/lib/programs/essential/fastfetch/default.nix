/**
  This module provides neofetch.
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
{

  environment.systemPackages = with pkgs; [
    fastfetch
  ];

}
