/**
  This module provides the OpenSSH server and client.

  The server accepts public-key logins only. The client is configured to connect to other hosts through a forwarded SSH
  agent. It does not support other identities. If you try to connect to something that requires a password or other key
  besides the one that's forwarded, it will fail.

  NOTE: THIS MODULE OPENS AN SSH SERVER ON PORT 22!!
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
{

  # ssh server is provided by nixos
  services.openssh = {
    enable = true;
    # automatically open 22
    openFirewall = true;
    settings = {
      PermitRootLogin = "no";
      PubkeyAuthentication = true;
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      # restrict login to main user
      AllowUsers = [ config.tr.username ];
    };
  };

  # add ssh key for main user
  users.users."${config.tr.username}".openssh.authorizedKeys.keys = [
    config.tr.pubkey
  ];

  # install waypipe for ssh wayland forwarding
  environment.systemPackages = [
    pkgs.waypipe
  ];

  # ssh client is provided by nixos (not home-manager)
  programs.ssh = {
    # do not set SSH_ASKPASS, authenticate with keys only
    enableAskPassword = false;
    # do not start a local ssh-agent, use the forwarded agent from logged in user
    startAgent = false;
    extraConfig = ''
      Host *
        ForwardAgent yes
        ServerAliveInterval 60
        ServerAliveCountMax 3
        PasswordAuthentication no
        KbdInteractiveAuthentication no
        PreferredAuthentications publickey
        HashKnownHosts yes
    '';
  };

}
