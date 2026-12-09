/**
  This module provides and configures micro.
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

      programs.micro = {
        enable = true;
        settings = {

          # NO TABS!!!
          tabstospaces = true;
          tabsize = 4;

          # specifically, for nix, 2 spaces.
          # i could do this for other files, but i don't want to right now.
          "ft:nix" = {
            tabsize = 2;
          };

          # mmm softwrap :3
          softwrap = true;

          # this is my custom theme, configured below
          colorscheme = "blackbox";
        };
      };

      # configure micro theme
      home.file.".config/micro/colorschemes/blackbox.micro" = {
        source = ./theme.micro;
        force = true;
      };

      # set micro as my default terminal editor
      home.sessionVariables = {
        VISUAL = "micro";
        EDITOR = "micro";
      };

    };

}
