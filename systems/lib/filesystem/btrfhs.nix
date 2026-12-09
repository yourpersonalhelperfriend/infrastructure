/**
  This module provides what I'm calling the Better Filesystem Hierarchy Standard or BTRFHS.
  Unlike the FHS, this standardizes the following hierarchy:

  /
  ├── config/
  └── unsafe/

  And, sets the permissions of config/ to `drwxrwxrwx`.

  A description of each directory can be found below:

  /
    The root directory. Owned by root.

  config/
    The directory containing this NixOS configuration.

  unsafe/
    A directory that can be used for impure abstractions. Nothing placed in this
    directory should EVER be managed by NixOS, to ensure reproducibility for the
    rest of the system.
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
{

  # note: these are also zfs datasets on most of my systems! you may notice that
  # not all datasets are included here. that is because the root dataset is implicit
  # and home is managed by users.users, not btrfhs
  # TODO: fix the acl, i think its broken
  systemd.tmpfiles.rules = [
    "d /unsafe 0777 root root - -"
    "d /config 0777 root root - -"
    "A /config/* - - - - user::rwx,group::rwx,other::rwx"
  ];

}
