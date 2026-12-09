/**
  This module provides cowsay and the moo command.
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
    neo-cowsay
  ];

  environment.shellAliases = {
    moo = "cowsay moo";
  };

}
