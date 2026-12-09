/**
  This module provides the whois utility.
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
    rdap
  ];

  environment.shellAliases = {
    whois = "rdap";
  };

}
