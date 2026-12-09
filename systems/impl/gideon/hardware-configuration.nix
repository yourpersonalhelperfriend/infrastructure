/**
  This module is gideon's hardware configuration.

  TODO: this is roxie's layout from nexus (two ssds, striped). Replace the disk ids with gideon's
  (ls -l /dev/disk/by-id on the machine), and the kernel modules with what nixos-generate-config
  finds there.

  Disk layout is as follows:

  first   TODO-first-disk-id
  ├── ESP   1G    vfat   /boot                      (unencrypted)
  ├── mesh  64M   ext4   /var/lib/cloudflare-warp   (unencrypted)
  └── zfs   rest  ┐
                  ├ rpool                           (encrypted)
  second  TODO-second-disk-id
  └── zfs   all   ┘
      ├── rpool/root          none
      ├── rpool/root/nixos    legacy  /
      ├── rpool/config        legacy  /config
      └── rpool/unsafe        legacy  /unsafe
*/
{
  config,
  lib,
  pkgs,
  modulesPath,
  inputs,
  ...
}:

{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
    inputs.disko.nixosModules.disko
  ];

  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "ahci"
    "usbhid"
    "usb_storage"
    "sd_mod"
  ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [ "kvm-intel" ];
  boot.extraModulePackages = [ ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.intel.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;

  disko.devices = {

    # disko labels each partition with its disk's name here and its own
    # (/dev/disk/by-partlabel/disk-first-ESP). the installed system finds its partitions by
    # those labels
    disk.first = {
      type = "disk";
      # by-id, never /dev/sdX: the kernel's sdX order is not stable across boots
      device = "/dev/disk/by-id/TODO-first-disk-id";
      content = {
        type = "gpt";
        partitions = {

          ESP = {
            size = "1G";
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
              # root-only. the default leaves the boot loader's random seed world-readable,
              # which bootctl warns about on every rebuild
              mountOptions = [ "umask=0077" ];
            };
          };

          # warp's state: the machine's mesh registration, and the token it enrolls with on
          # its first boot. it sits outside the encrypted pool because the initrd has to be on
          # the mesh before anyone has typed the passphrase (see
          # lib/programs/essential/warp/initrd.nix). ext4, because warp rewrites its files in
          # place, and a journal plus real permissions handle that better than the ESP's vfat
          mesh = {
            size = "64M";
            content = {
              type = "filesystem";
              format = "ext4";
              mountpoint = "/var/lib/cloudflare-warp";
              mountOptions = [ "noatime" ];
            };
          };

          zfs = {
            size = "100%";
            content = {
              type = "zfs";
              pool = "rpool";
            };
          };

        };
      };
    };

    disk.second = {
      type = "disk";
      device = "/dev/disk/by-id/TODO-second-disk-id";
      content = {
        type = "gpt";
        partitions.zfs = {
          size = "100%";
          content = {
            type = "zfs";
            pool = "rpool";
          };
        };
      };
    };

    # with no `mode`, the pool's disks are striped
    zpool.rpool = {
      type = "zpool";

      # ashift=12 for 4k sectors (ssds lie about being 512b), and autotrim so the ssd learns
      # about freed blocks continuously
      options = {
        ashift = "12";
        autotrim = "on";
      };

      # inherited by every dataset, so the initrd asks for exactly one passphrase.
      # encryption can never be changed once the pool exists
      rootFsOptions = {
        mountpoint = "none";
        encryption = "aes-256-gcm";
        keyformat = "passphrase";
        # install time only. disko creates the pool by reading the passphrase from this file
        # on the installer, where nixos-anywhere puts it (--disk-encryption-keys /tmp/zfs.key
        # <local file>)
        keylocation = "file:///tmp/zfs.key";
        compression = "lz4";
        # zfs on linux defaults to NO acls
        acltype = "posixacl";
        xattr = "sa";
      };
      # once the pool exists, the passphrase is asked for instead. the installed system has no
      # key file anywhere, and every boot stops in the initrd and asks (see
      # lib/filesystem/remote-unlock.nix)
      postCreateHook = ''
        zfs set keylocation=prompt rpool
      '';

      # legacy mountpoints: nixos mounts these from fileSystems (which disko generates from
      # `mountpoint`), and zfs never automounts anything on its own
      datasets = {
        # a container for the os itself, so it can be swapped out or snapshotted
        # independently of /config and /unsafe
        "root" = {
          type = "zfs_fs";
          options.mountpoint = "none";
        };
        "root/nixos" = {
          type = "zfs_fs";
          mountpoint = "/";
          options.mountpoint = "legacy";
        };
        "config" = {
          type = "zfs_fs";
          mountpoint = "/config";
          options.mountpoint = "legacy";
        };
        "unsafe" = {
          type = "zfs_fs";
          mountpoint = "/unsafe";
          options.mountpoint = "legacy";
        };
      };
    };

  };
}
