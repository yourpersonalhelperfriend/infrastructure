/**
  This module provides the Cloudflare Warp client.

  On its own the client isn't enrolled anywhere. tr.warp.connector makes the host a Mesh node
  (a WARP Connector): a node in the Zero Trust mesh dashboard, with a stable mesh IP.
  tr.warp.initrd (./initrd.nix) puts that node on the mesh from the initrd too.

  ENROLLING: each host is its OWN node with its OWN token, created in the Zero Trust dashboard
  (Networks -> Mesh). The token goes into warp's state dir, at
  /var/lib/cloudflare-warp/connector-token, and the host enrolls with it the first time it
  finds no registration there. It never enters the nix store, or git in plain text.

  The token comes from the warp-connector-<host> key of secrets/hosts.sops.yaml, which every
  Mesh node needs (without it, the host fails to evaluate, and the message says how to add it).
  An activation
  script copies it into the state dir. When that dir is its own filesystem (the mesh partition,
  see ./initrd.nix), only while it's mounted. at boot, activation runs before it is, and the
  copy would land underneath it; the copy from the last activation is on the partition
  already, and so is the one an install makes (nixos-install activates with the disks
  mounted). It's a real file there, so the initrd, which mounts the same partition, enrolls
  with it too, and nothing has to be appended to the initrd. When the secret doesn't decrypt,
  the file stays as it is. Once a host has its registration, the token is only used to enroll
  again.

  The registration this creates (reg.json, next to the token) is the host's mesh identity and
  IP. To re-enroll on purpose, run `warp-cli registration delete` and restart warp-connect.
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
let
  warp = config.services.cloudflare-warp;
  tokenPath = "${warp.rootDir}/connector-token";
  tokenKey = "warp-connector-${config.host.name}";
  ownFs = config.fileSystems ? ${warp.rootDir};
  secret = config.sops.secrets.${tokenKey}.path;
in
{

  imports = [ ./initrd.nix ];

  options.tr.warp.connector.enable = lib.mkEnableOption "enrolling this host as a WARP Connector (a Cloudflare Mesh node)";

  config = lib.mkMerge [

    {
      # enable warp
      services.cloudflare-warp = {
        package = pkgs.cloudflare-warp;
        enable = true;
      };

      # need to do this to be able to create routes in the dashboard
      boot.kernel.sysctl."net.ipv4.ip_forward" = 1;

      # the upstream unit makes /etc/resolv.conf writable for warp-svc, and systemd refuses to
      # start the unit at all when that path doesn't exist yet, which is the case early in the
      # first boot of a fresh install (a vm test caught it). "-" makes the path optional
      systemd.services.cloudflare-warp.serviceConfig.ReadWritePaths = lib.mkForce [
        warp.rootDir
        "-/etc/resolv.conf"
      ];
    }

    (lib.mkIf config.tr.warp.connector.enable {

      # a connector routes traffic, so it needs ipv6 forwarding too, and must still accept
      # router advertisements with forwarding on (accept_ra=2)
      boot.kernel.sysctl = {
        "net.ipv6.conf.all.forwarding" = 1;
        "net.ipv6.conf.all.accept_ra" = 2;
      };

      # enroll once, then keep the tunnel up (see ./connect.nix)
      systemd.services.warp-connect = {
        description = "Enroll and connect this host as a Mesh node";
        wantedBy = [ "multi-user.target" ];
        wants = [ "network-online.target" ];
        requires = [ "cloudflare-warp.service" ];
        after = [
          "cloudflare-warp.service"
          "network-online.target"
        ];
        serviceConfig = {
          ExecStart = import ./connect.nix {
            inherit pkgs;
            warpCli = "${warp.package}/bin/warp-cli";
            stateDir = warp.rootDir;
          };
          Restart = "on-failure";
          RestartSec = 30;
        };
      };

    })

    # see the doc comment. when the secret is missing (say it didn't decrypt), the file stays
    (lib.mkIf config.tr.warp.connector.enable {
      assertions = [
        {
          assertion = lib.elem tokenKey config.tr.hostsSopsKeys;
          message = ''
            ${config.host.name} is a Mesh node (tr.warp.connector), so secrets/hosts.sops.yaml needs
            the token it enrolls with, as ${tokenKey}. create a node named ${config.host.name} in the
            Zero Trust dashboard (Networks -> Mesh) and add its token, from systems/ (the one-time
            sops setup is in infra/README.md):

              sops set secrets/hosts.sops.yaml '["${tokenKey}"]' "\"$(read -rsp 'token: ' t; echo "$t")\""
              git add secrets/hosts.sops.yaml
          '';
        }
      ];
      sops.secrets.${tokenKey} = { };
      system.activationScripts.warp-connector-token = {
        deps = [ "setupSecrets" ];
        text = ''
          if [ ! -s ${secret} ]; then
            echo "warning: no ${tokenKey} secret, keeping ${tokenPath} as it is" >&2
          ${lib.optionalString ownFs ''
            elif ! ${pkgs.util-linux}/bin/mountpoint -q ${warp.rootDir}; then
              echo "${warp.rootDir} isn't mounted (yet), not touching its token"
          ''}else
            install -D -m 600 ${secret} ${tokenPath}
          fi
        '';
      };
    })

  ];

}
