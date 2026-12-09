/**
  This module provides `findf`, a simple bash alias for `find` that recursively finds a file starting at the cwd.
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
{
  environment.shellAliases = {
    findf = "find . -name";
  };
}
