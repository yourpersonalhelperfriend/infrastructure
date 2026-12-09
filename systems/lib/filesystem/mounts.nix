/**
  This module refuses a switch to a configuration that mounts a filesystem the machine doesn't
  have.

  nixos-rebuild never creates a partition or a dataset. It only mounts what the install
  created from the machine's disk-config.nix. When a configuration mounts something the disks
  don't have, that mount fails, and systemd answers by dropping the running system into
  emergency mode in the middle of the switch: ssh and the mesh are gone on the spot, and every
  boot after it ends the same way. So such a switch is refused before it changes anything.
  That covers a machine whose disks were laid out before its disk-config.nix existed, and a
  filesystem that was added there after the machine was installed (see "Changing the disks" in
  README.md).
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
{

  system.preSwitchChecks.mounts = lib.concatMapStrings (fs: ''
    ${
      if fs.fsType == "zfs" then
        "${config.boot.zfs.package}/bin/zfs list ${fs.device} >/dev/null 2>&1"
      else if lib.hasPrefix "/dev/" fs.device then
        "[ -e ${fs.device} ]"
      else
        "true"
    } || {
      echo "You are trying to mount a filesystem that doesn't exist (this rebuild wants to mount ${fs.device} at ${fs.mountPoint}). If you continue, you will break things. If this change was intended, please reinstall with nixos-anywhere instead." >&2
      exit 1
    }
  '') (lib.attrValues config.fileSystems);

}
