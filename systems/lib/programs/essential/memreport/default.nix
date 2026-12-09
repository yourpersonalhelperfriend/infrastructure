/**
  This module provides memreport, which shows how much RAM is really in use. `free` counts ZFS's read
  cache (ARC) as used, but the ARC gives memory back when programs need it, so memreport counts the part
  of it that can shrink as free and lists the biggest processes.
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
{

  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "memreport";
      runtimeInputs = [ pkgs.gawk pkgs.procps ];
      text = builtins.readFile ./memreport.sh;
    })
  ];

}
