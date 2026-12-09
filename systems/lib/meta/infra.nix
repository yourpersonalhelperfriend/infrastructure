/**
  This module holds what every host shares with the infra config (infra/): the domain and Cloudflare
  account that deploys reach the hosts through, and where the repo's sops files live.

  It also sets up sops-nix the same way on every host: a host decrypts secrets with its own ssh host
  key, and a secret named without a file comes from secrets/hosts.sops.yaml.

  every secret a host uses is required: a host that lacks one fails to evaluate. the module that
  uses a secret asserts that its key is in the file (tr.hostsSopsKeys), with a message that says
  how to add it. sops-nix would refuse the build too, but less clearly, and not before it has
  read a file that may not exist.
*/
{
  lib,
  config,
  ...
}:
{

  options.tr = {

    cloudflare = {
      # the account the tunnels and the Access apps belong to. not secret
      accountId = lib.mkOption { type = lib.types.str; };
      # the zone the hosts' public names are in
      domain = lib.mkOption { type = lib.types.str; };
      # the names under the zone, e.g. ssh.<host>.<subdomain>.<domain>
      subdomain = lib.mkOption { type = lib.types.str; };
    };

    # the directory with the repo's sops files, set by the flake
    secrets = lib.mkOption { type = lib.types.path; };

    # the top-level keys of secrets/hosts.sops.yaml (none while it doesn't exist). sops keeps
    # them in plain text, one per line, so nothing has to be decrypted to read them
    hostsSopsKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default =
        let
          file = config.tr.secrets + "/hosts.sops.yaml";
          keyOf = line: lib.defaultTo [ ] (builtins.match "([A-Za-z0-9_.-]+):.*" line);
          keys = lib.concatMap keyOf (lib.splitString "\n" (builtins.readFile file));
        in
        # "sops" is sops' own metadata, not a secret
        if builtins.pathExists file then lib.remove "sops" keys else [ ];
      defaultText = lib.literalMD "the top-level keys of `secrets/hosts.sops.yaml`";
      description = "The keys secrets/hosts.sops.yaml has. Modules assert that the keys they use are here.";
    };

  };

  config = {

    tr.cloudflare = {
      # TODO: the Cloudflare account and zone the deploys go through
      accountId = "TODO-cloudflare-account-id";
      domain = "example.com";
      subdomain = "infra";
    };

    sops.defaultSopsFile = config.tr.secrets + "/hosts.sops.yaml";
    sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];

  };

}
