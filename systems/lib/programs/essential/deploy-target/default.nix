/**
  This module lets GitHub Actions deploy this host. The deploy logic lives in the workflow
  (infra/deploy.sh). The host only has to let it in.

  The deploy logs in as `deploy` and runs nixos-rebuild against this host, so `deploy` may copy
  store paths here and use sudo without a password. That makes its key root-equivalent. Only main
  can deploy, because the key lives in the GitHub environment `production`, which only main can use.

  The host keeps no port open for this. cloudflared serves its ssh at ssh.<host>.<subdomain>.<domain>
  through a Cloudflare Tunnel, behind Cloudflare Access. The tunnel, its name and the Access app are
  made by infra/ (OpenTofu) for every host with this module enabled. Its id and secret only exist
  after the first apply, so cloudflared starts once `tunnelId` is set.
*/
{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.tr.deployTarget;
  host = config.networking.hostName;
in
{

  options.tr.deployTarget = {
    enable = lib.mkEnableOption "deploys from GitHub Actions, over ssh through a Cloudflare Tunnel";
    authorizedKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Public keys that may log in as `deploy` (the deploy key from `tofu output`).";
    };
    tunnelId = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "The id of this host's tunnel, from `tofu output tunnel_ids`.";
    };
    hostKey = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "This host's ssh host key (`ssh-ed25519 AAAA...`). Deploys refuse a host that shows another one.";
    };
    sshName = lib.mkOption {
      type = lib.types.str;
      default = "ssh.${host}.${config.tr.cloudflare.subdomain}.${config.tr.cloudflare.domain}";
      description = "The public name the tunnel serves this host's ssh on, and the name deploys ssh to. Only the VM test sets it, to reach its host without a tunnel.";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        users.groups.deploy = { };
        users.users.deploy = {
          isSystemUser = true;
          group = "deploy";
          # nixos-rebuild runs commands over ssh, so it needs a real shell, and nix wants a home for its caches
          shell = pkgs.bashInteractive;
          home = "/var/lib/deploy";
          createHome = true;
          openssh.authorizedKeys.keys = cfg.authorizedKeys;
        };
        services.openssh.settings.AllowUsers = [ "deploy" ];
        nix.settings.trusted-users = [ "deploy" ];
        security.sudo.extraRules = [
          {
            users = [ "deploy" ];
            commands = [
              {
                command = "ALL";
                options = [ "NOPASSWD" ];
              }
            ];
          }
        ];
      }

      (lib.mkIf (cfg.tunnelId != null) {
        # cloudflared wants the tunnel secret inside a json credentials file. sops-nix assembles it at
        # activation, so the secret never lands in the nix store
        sops.secrets."tunnel-${host}" = { };
        sops.templates."cloudflared-${host}.json".content = builtins.toJSON {
          AccountTag = config.tr.cloudflare.accountId;
          TunnelID = cfg.tunnelId;
          TunnelSecret = config.sops.placeholder."tunnel-${host}";
        };
        services.cloudflared = {
          enable = true;
          tunnels.${cfg.tunnelId} = {
            credentialsFile = config.sops.templates."cloudflared-${host}.json".path;
            ingress.${cfg.sshName} = "ssh://localhost:22";
            default = "http_status:404";
          };
        };
      })
    ]
  );

}
