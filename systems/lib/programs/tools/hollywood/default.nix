/**
  This module provides hollywood.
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
    hollywood
  ];

}
