/**
  This module provides the minimal configuration required by all NixOS systems in this repository. It must be imported
  by each NixOS entrypoint. It tries to be minimal.

  Its purpose is to allow the operating system to be built from this configuration in the first place. The attributes
  here ensure this configuration builds a functional operating system that can reproduce itself using the `system`
  command.
*/
{
  lib,
  config,
  options,
  pkgs,
  inputs,
  ...
}:
{

  imports = [
    # import shared defs
    ./shared.nix
    # import what the hosts share with infra/ (cloudflare, sops)
    ./infra.nix
    # import hidpi tty fonts if the kernel is < 6.8
    inputs.nixos-hardware.nixosModules.common-hidpi
    # import nix-monitored to wrap builds with nom
    inputs.nix-monitored.nixosModules.default
  ];

  # nix-monitored needs to be enabled explicitly
  nix.monitored.enable = true;

  # the following is required to allow the system to use this configuration
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # the following is required to authenticate with private repositories (if an input ever is one)
  # and bypass rate limits and throttling while using nixpkgs. the token is a secret, so it isn't
  # in nix.conf, which is world-readable and in the nix store: it's the github-access-token key of
  # secrets/hosts.sops.yaml, and nix.conf includes the file sops-nix renders from it at
  # activation. that file is readable by root and wheel only. flake inputs are fetched by
  # whichever nix process evaluates (not the daemon), so that's sudo/root and my own user.
  # anyone else's nix skips the include ("!": a file it can't read or that isn't there is
  # ignored) and fetches without a token. (deploys don't use it: the workflow evaluates with a
  # token of its own.) every host needs the key
  assertions = [
    {
      assertion = lib.elem "github-access-token" config.tr.hostsSopsKeys;
      message = ''
        secrets/hosts.sops.yaml needs the github token nix fetches with on the hosts, as
        github-access-token: a fine-grained token, read-only Contents on any private flake inputs. add
        the bare token, from systems/ (the one-time sops setup is in infra/README.md):

          sops set secrets/hosts.sops.yaml '["github-access-token"]' "\"$(read -rsp 'token: ' t; echo "$t")\""
          git add secrets/hosts.sops.yaml
      '';
    }
  ];
  sops.secrets.github-access-token = { };
  sops.templates."nix-access-tokens.conf" = {
    content = "access-tokens = github.com=${config.sops.placeholder.github-access-token}\n";
    group = "wheel";
    mode = "0440";
  };
  nix.extraOptions = ''
    !include ${config.sops.templates."nix-access-tokens.conf".path}
  '';

  # the following is required to allow nix to be managed by sudoers more easily
  nix.settings.trusted-users = [
    "root"
    "@wheel"
  ];

  # the following allow the system to understand the keyboard and show a tty
  i18n.defaultLocale = "en_US.UTF-8";
  console.keyMap = "us";

  # the following allows unfree programs, which i use a lot of :(
  nixpkgs.config.allowUnfree = true;

  # the following programs must exist on every system
  # TODO: possibly add manpages, as well as most/all of the other default nixos programs. might be useful to decouple from that requirement. see tom-ricci/dotfiles/lib/meta/nixos.nix
  environment.systemPackages = [
    # ...obviously
    pkgs.coreutils
    # required for downloading stuff
    pkgs.curl
    # required for editing stuff. generally, i'd use micro over nano, but
    # that requires configuration w/ home-manager, so i'd rather have nano
    # as a backup.
    pkgs.nano
    # oftentimes i need to make passwords and it would be unwise
    # to rebuild the system to install mkpassword before using it.
    pkgs.mkpasswd
    # bashInteractive is necessary because sometimes nix doesn't like to have
    # an interactive bash shell, only a non-interactive one
    pkgs.bashInteractive
    # finally, i need system-scripts to update my system!! well, not really,
    # but i like using it.
    inputs.system-scripts.packages."${pkgs.stdenv.hostPlatform.system}".system-scripts
  ];

  # the following sets up environment variables that the system must have
  environment.variables = {
    # system-scripts gets the config location from an environment variable
    SYSTEM_SCRIPTS_CONFIG_ROOT = config.tr.configdir;
    # i need to allow unfree programs here, too, because nix-shell reads from
    # an environment variable to determine whether it can use unfree programs,
    # not from nixpkgs.config.allowUnfree
    NIXPKGS_ALLOW_UNFREE = 1;
  };

  # the following enables automatic garbage collection, lowering disk usage
  nix.gc.automatic = true;
  nix.gc.dates = "weekly";

  # This option defines the first version of NixOS you have installed on this particular machine,
  # and is used to maintain compatibility with application data (e.g. databases) created on older NixOS versions.
  #
  # Most users should NEVER change this value after the initial install, for any reason,
  # even if you've upgraded your system to a new NixOS release.
  #
  # This value does NOT affect the Nixpkgs version your packages and OS are pulled from,
  # so changing it will NOT upgrade your system - see https://nixos.org/manual/nixos/stable/#sec-upgrading for how
  # to actually do that.
  #
  # This value being lower than the current NixOS release does NOT mean your system is
  # out of date, out of support, or vulnerable.
  #
  # Do NOT change this value unless you have manually inspected all the changes it would make to your configuration,
  # and migrated your data accordingly.
  #
  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "24.11"; # Did you read the comment?

}
