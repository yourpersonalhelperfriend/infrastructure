/**
  This module provides a ZFS filesystem, along with automated backups.
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
{

  # enable zfs
  boot.supportedFilesystems = [ "zfs" ];
  boot.zfs.package = pkgs.zfs_2_4;

  # todo: nix compiler recommends setting this to false, see nix options docs
  boot.zfs.forceImportRoot = false;

  # enable autoscrub for lower disk usage
  services.zfs.autoScrub.enable = true;

  # TODO: backup with syncoid, and encrypt everything
  #  # I use sanoid for snapshots.
  #  #
  #  # this config ensures there are snapshots of:
  #  # - the last 24 hours
  #  # it used to ensure days, months, and years, but there's no reason for that. ive never needed more than 15 minutes ago
  #  # (it takes up so much disk space)
  #  services.sanoid = {
  #    enable = true;
  #    templates.backup = {
  #      # autosnap and autoprune ensure each snapshot is taken and expired ones are deleted
  #      autosnap = true;
  #      autoprune = true;
  #
  #      hourly = 24;
  #    };
  #
  #    # this backs up everything in the rpool dataset and its children. on all of my systems, every mounted dataset should
  #    # be a child of rpool, so this should work
  #    datasets = {
  #      "rpool/home" = {
  #        recursive = "zfs";
  #        useTemplate = [ "backup" ];
  #      };
  #      "rpool/config" = {
  #        recursive = "zfs";
  #        useTemplate = [ "backup" ];
  #      };
  #    };
  #  };

}
