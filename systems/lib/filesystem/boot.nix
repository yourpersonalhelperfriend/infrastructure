/**
  This module provides an EFI bootloader that boots the system using systemd.
  It also, optionally, configures Plymouth to provide a graphical boot.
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
    tr.graphicalboot = lib.mkOption {
      type = lib.types.bool;
    };
  };

  config = lib.mkMerge [
    (lib.mkIf config.tr.graphicalboot {

      # silence stage 1 boot output
      boot.consoleLogLevel = 3;
      boot.initrd.verbose = false;

      boot.kernelParams = [
        "quiet"
        "splash"
        "intremap=on"
        "boot.shell_on_fail"
        "udev.log_priority=3"
        "rd.systemd.show_status=auto"
      ];

      # use plymouth to display graphical boot after
      boot.plymouth.enable = true;
      # todo: choose good font, logo, theme, etc.
      boot.plymouth.font = "${pkgs.hack-font}/share/fonts/truetype/Hack-Regular.ttf";
      boot.plymouth.logo = "${pkgs.nixos-icons}/share/icons/hicolor/128x128/apps/nix-snowflake.png";
    })
    ({
      boot.loader.systemd-boot.enable = true;
      boot.loader.efi.canTouchEfiVariables = true;
      # after 344 generations, /boot on seraphine is almost full and the store is almost 200gb.
      # so, i've decided to limit generations to 64. this should fit well within the average boot drive.
      boot.loader.systemd-boot.configurationLimit = 64;

      # systemd 260 and 261 have a bug: `bootctl install` adds a new boot entry to the END of
      # the firmware's boot order, where it used to go first. everything the firmware already
      # lists then comes before a freshly installed system: the entry of the system that was
      # on the disks before, a usb stick, the network. installing a second time moves an
      # entry that already exists to the front, so do that. (fixed upstream after 261: once
      # nixpkgs has that, this can go, and tests/install.nix will say if it went too early)
      boot.loader.systemd-boot.extraInstallCommands = ''
        if [ "''${NIXOS_INSTALL_BOOTLOADER:-}" = 1 ]; then
          ${config.systemd.package}/bin/bootctl --esp-path=${config.boot.loader.efi.efiSysMountPoint} install
        fi
      '';
    })
  ];

}
