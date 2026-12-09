/**
  This module provides Docker Engine. It is not in rootless mode, so you will need to add the `docker` group to any
  users that need access to Docker.
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
{

  virtualisation.docker = {
    enable = true;
    enableOnBoot = true;
    # recommended storage driver by docker
    storageDriver = "overlay2";
    # run `docker system prune` every week. doesn't prune volumes
    autoPrune.enable = true;
  };

}
