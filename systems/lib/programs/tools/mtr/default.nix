/**
  This module provides mtr.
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
    mtr
  ];

}
