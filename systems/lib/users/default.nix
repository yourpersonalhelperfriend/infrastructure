/**
  This module provides the user of this system.
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
let
  # my password's hash (mkpasswd -m sha-512), the user-password-hash key of
  # secrets/hosts.sops.yaml. it's for me and root alike. sops-nix decrypts it into
  # /run/secrets-for-users before the users are set up
  passwordFile = config.sops.secrets.user-password-hash.path;
in
{

  # allow adding, removing, and editing users
  # i'd rather this not be the case, but sometimes
  # programs need to add their own users
  users.mutableUsers = true;

  # me!
  users.users."${config.tr.username}" = {

    # designates this user as a user that is used by a person, not the system
    isNormalUser = true;

    # Groups synced with desktop configuration. Add a group here? Add it over there too.
    #
    #
    # What do these groups mean?
    # wheel makes this user a sudoer
    # audio allows this user to record and listen to audio
    # video allows this user to use the gpu and interact with webcams
    # pipewire allows this user to access realtime pipewire scheduling for low-latency a/v
    # networkmanager allows this user to connect, disconnect, and otherwise manage networks
    # cdrom allows this user to access optical media
    # users is the default group of a user
    # plugdev allows this user to access non-optical media (flash memory, external hard drives, etc)
    # input allows the user to use input devices like the keyboard, mouse, and gamepads
    # docker allows the user to manage docker containers
    # gamemode allows the user to use gamemode
    # wireshark allows the user to use wireshark
    # libvirtd allows the user to use and configure virtual machines
    extraGroups = [
      "wheel"
      "audio"
      "video"
      "pipewire"
      "networkmanager"
      "cdrom"
      "users"
      "plugdev"
      "input"
      "docker"
      "gamemode"
      "wireshark"
      "libvirtd"
    ];

    # see the password below
    hashedPasswordFile = passwordFile;
  };

  # the password, for me and root. with mutableUsers, nixos only uses it when it CREATES an
  # account, i.e. at install: an account that exists keeps whatever password it has. so on a
  # host that isn't reinstalled, passwd changes it, and a new hash in sops doesn't
  assertions = [
    {
      assertion = lib.elem "user-password-hash" config.tr.hostsSopsKeys;
      message = ''
        secrets/hosts.sops.yaml needs the password of ${config.tr.username} and root, as
        user-password-hash: its sha-512 hash. add it, from systems/ (the one-time sops setup is in
        infra/README.md):

          sops set secrets/hosts.sops.yaml '["user-password-hash"]' "\"$(nix shell nixpkgs#mkpasswd -c mkpasswd -m sha-512)\""
          git add secrets/hosts.sops.yaml
      '';
    }
  ];
  sops.secrets.user-password-hash.neededForUsers = true;
  users.users.root.hashedPasswordFile = passwordFile;

  # copy sudo behavior seen on most other distros where sudo doesn't have a timeout
  security.sudo = {
    enable = true;
    extraConfig = ''
      Defaults timestamp_type=ppid
      Defaults timestamp_timeout=-1
    '';
  };

}
