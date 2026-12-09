/**
  This module provides cmatrix.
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
    cmatrix
  ];

}
