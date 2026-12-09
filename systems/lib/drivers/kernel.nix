/**
  This module provides version 6.18 of the Linux kernel.
  TODO: version 18 drops lts in on 1/1/2029, update by then at the latest.
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
{

  boot.kernelPackages = pkgs.linuxPackages_6_18;

  boot.kernel.sysctl."kernel.sysrq" = 1; # allow chorded Alt+SysRq R,E,I,S,U,B to reboot on softlock

}
