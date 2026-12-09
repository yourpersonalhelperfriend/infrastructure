/**
  This module implements gideon.

  It is built the nexus way: an encrypted zfs root unlocked over the mesh, and one warp
  registration shared by the initrd and the running system (see "Installing a machine" in
  ../../README.md for how it gets installed).

  Before the first install, fill in everything marked TODO here and in hardware-configuration.nix.
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
{

  imports = [

    # DRIVERS
    ../../lib/drivers/kernel.nix
    ../../lib/drivers/network.nix

    # FILESYSTEM & HW CONFIG
    ./hardware-configuration.nix
    ../../lib/filesystem/boot.nix
    ../../lib/filesystem/btrfhs.nix
    ../../lib/filesystem/zfs.nix
    ../../lib/filesystem/mounts.nix
    ../../lib/filesystem/remote-unlock.nix

    # PROGRAMS
    ../../lib/programs/essential
    ../../lib/programs/tools

    # USERS
    ../../lib/users

  ];

  # disable plymouth
  tr.graphicalboot = false;

  # network drivers need some options. host.id is random (see lib/drivers/network.nix)
  # it needs to be explicitly defined and can NEVER CHANGE or else zfs won't import zpools
  host.id = "1a4ebd2a";

  # host.name is the hostname of the system on the network
  host.name = "gideon";

  # we need warp here to connect to the system
  # it runs both in the initrd and regular system
  tr.warp.connector.enable = true;
  tr.warp.initrd.enable = true;

  # we enble remote unlock so we can log in to the system
  # otherwise i would need to drive to the server in person :(
  tr.remoteUnlock = {
    enable = true;
    pool = "rpool";
    # the webhook url is a secret, so it's not here: it's the unlock-webhook key of
    # secrets/hosts.sops.yaml (see lib/filesystem/remote-unlock.nix)
    message = ''
      ${config.host.name} is locked. Unlock it with:

      ```bash
      ssh -tt -o HostKeyAlias=${config.host.name}-initrd root@{mesh_ip} systemd-tty-ask-password-agent --watch
      ```
    '';
  };

  # github actions deploys roxie (lib/programs/essential/deploy-target). the deploy key and the
  # tunnel id come from the first `nix run .#infra-apply` (see infra/README.md)
  tr.deployTarget = {
    enable = true;
    # TODO: deploy_public_key from the first `nix run .#infra-apply`
    authorizedKeys = [ ];
    # TODO: tunnel_ids.gideon from the first infra-apply
    tunnelId = null;
    # TODO: gideon's ssh host key (the public half), made before the install (README.md)
    hostKey = null;
  };

  # close all ports besides 22 for now
  networking.firewall = {
    allowedTCPPorts = [ 22 ];
  };

  # TODO: power-profiles
  # TODO: nixos-hardware
  hardware.enableRedistributableFirmware = true;
  hardware.cpu.intel.updateMicrocode = true;

}
