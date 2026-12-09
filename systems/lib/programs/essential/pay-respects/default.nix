/**
  This module provides pay-respects with fuck cross-compat.
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
{

  home-manager.users."${config.tr.username}" =
    {
      lib,
      config,
      options,
      pkgs,
      ...
    }:
    {
      programs.pay-respects = {
        enable = true;
        options = [
          "--alias"
          "fuck"
        ];
        enableBashIntegration = true;
      };
    };

}
