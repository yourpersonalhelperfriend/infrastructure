/**
  This module provides non-essential tooling.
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
    ./cmatrix
    ./cowsay
    ./findf
    ./hollywood
    ./mtr
    ./rdap
  ];

}
