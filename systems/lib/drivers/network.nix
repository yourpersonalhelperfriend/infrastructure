/**
  This module provides networkmanager as the network driver. It also provides options to configure the hostname and ID
  on a per-system basis.
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
{

  options = {
    # this is to configure networking.hostName
    host.name = lib.mkOption {
      type = lib.types.str;
      description = "The hostname that the network will identify this machine by.";
    };
    # and this is for networking.hostId. it's weird that this is
    # a networking feature, because it's primarily used for zfs, but wtvr
    host.id = lib.mkOption {
      type = lib.types.str;
      description = ''
        The 32-bit host ID of the machine, formatted as 8 hexadecimal characters.

        You should try to make this ID unique among your machines. You can
        generate a random 32-bit ID using the following commands:

        `head -c 8 /etc/machine-id`

        (this derives it from the machine-id that systemd generates) or

        `head -c4 /dev/urandom | od -A none -t x4`

        The primary use case is to ensure when using ZFS that a pool isn't imported
        accidentally on a wrong machine.
      '';
    };
  };

  config = {
    # provide network driver
    networking.networkmanager.enable = true;
    # configure it
    networking.hostId = config.host.id;
    networking.hostName = config.host.name;
    # set dns servers
    networking.networkmanager.dns = "none";
    networking.nameservers = [
      "1.1.1.1"
      "1.0.0.1"
    ];
  };

}
