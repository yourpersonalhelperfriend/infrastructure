/**
  This module puts a host on the Cloudflare mesh from its initrd (tr.warp.initrd.enable), as
  the same Mesh node as the running system: same registration, same mesh IP, traffic in both
  directions. A machine waiting for its ZFS passphrase is reachable exactly like it is when
  it's up.

  ONE REGISTRATION, ONE COPY: warp's whole identity is its state dir,
  /var/lib/cloudflare-warp (reg.json holds the registration and its keys; everything else
  there is cached config, local settings, and logs). this module expects that dir to be its
  own small UNENCRYPTED filesystem, which the host's disk-config.nix declares (the "mesh"
  partition). the initrd then mounts the same copy the running system uses:

    initrd   mounts it, runs warp-svc from it, and stops warp-svc and unmounts it again
             before switching to the real root
    stage 2  mounts it at the same path, and only then starts warp-svc

  only one of the two ever runs warp-svc, and both work on the one copy, so nothing can drift.
  whichever of them first finds no registration there enrolls, with the token next to it (see
  ./default.nix). on a freshly installed machine that's the initrd of the first boot, so the
  machine is on the mesh before anyone has unlocked it once.
  that matters because warp rewrites its registration in place while running (it rotates
  its tunnel keys), so a copy baked into the initrd image at rebuild time would silently fall
  behind the real one.

  SECURITY: the registration on that partition is plaintext, so physical access to the disk
  is enough to clone the host onto the mesh. that changes little in practice: physical
  access already means being able to tamper with the unencrypted kernel and initrd on /boot
  and capture the passphrase. if a disk is ever lost, delete the host's registration in the
  Zero Trust dashboard.

  REQUIREMENTS: the same ones cloudflare's own minimal container image (cloudflare/mesh) runs
  warp-svc with. that's a dbus system bus, nftables (userland and kernel modules), and
  /dev/net/tun, with no systemd-resolved, networkmanager, or logind, which the initrd doesn't
  have either.

  It complements lib/filesystem/remote-unlock.nix, which provides the initrd's networking,
  sshd, and the passphrase prompt; this only adds the mesh.
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
let

  warp = config.services.cloudflare-warp.package;
  stateDir = config.services.cloudflare-warp.rootDir;
  stateFs = config.fileSystems.${stateDir} or null;

  # the unwrapped binaries. the package's bin/ entries are bash wrappers that only prepend
  # nftables (warp-svc) or desktop-file-utils (warp-cli) to PATH; the initrd gets nft on
  # its PATH directly instead
  warpSvc = "${warp}/bin/.warp-svc-wrapped";
  warpCli = "${warp}/bin/.warp-cli-wrapped";

  # the kernel side of the firewall warp-svc installs (table inet cloudflare-warp: reject,
  # conntrack, socket/tproxy matching) and of the nat a mesh node may do. stage 2 gets these
  # autoloaded on demand; the initrd only contains what's listed
  nftModules = [
    "nf_tables"
    "nf_conntrack"
    "nf_defrag_ipv4"
    "nf_defrag_ipv6"
    "nf_reject_ipv4"
    "nf_reject_ipv6"
    "nf_socket_ipv4"
    "nf_socket_ipv6"
    "nf_tproxy_ipv4"
    "nf_tproxy_ipv6"
    "nft_chain_nat"
    "nft_compat"
    "nft_ct"
    "nft_fib"
    "nft_fib_inet"
    "nft_fib_ipv4"
    "nft_fib_ipv6"
    "nft_limit"
    "nft_masq"
    "nft_nat"
    "nft_reject"
    "nft_reject_inet"
    "nft_reject_ipv4"
    "nft_reject_ipv6"
    "nft_socket"
    "nft_tproxy"
  ];

  # wait for the daemon, enroll if needed, connect (shared with the running system)
  connectScript = import ./connect.nix {
    inherit pkgs warpCli stateDir;
  };

  # same forwarding the running system has (./default.nix), so the node
  # behaves the same whichever phase it's in
  forwardingScript = pkgs.writeShellScript "warp-forwarding" ''
    echo 1 > /proc/sys/net/ipv4/ip_forward
    echo 1 > /proc/sys/net/ipv6/conf/all/forwarding
    echo 2 > /proc/sys/net/ipv6/conf/all/accept_ra
  '';

in
{

  options.tr.warp.initrd.enable = lib.mkEnableOption "this host's Mesh node in its initrd too, so it's on the mesh while it waits for its ZFS passphrase";

  config = lib.mkIf config.tr.warp.initrd.enable {

    assertions = [
      {
        assertion = stateFs != null;
        message = "tr.warp.initrd needs ${stateDir} on its own unencrypted filesystem (fileSystems.\"${stateDir}\")";
      }
      {
        assertion = config.boot.initrd.network.enable;
        message = "tr.warp.initrd needs the initrd's network, from lib/filesystem/remote-unlock.nix";
      }
    ];

    # ==================== STAGE 2 ====================

    # never let warp-svc run on the bare mountpoint if the partition failed to mount: it would
    # come up with no registration and no token. requiring the mount makes that a loud failure
    systemd.services.cloudflare-warp.unitConfig.RequiresMountsFor = [ stateDir ];

    # ==================== STAGE 1 ====================

    boot.initrd = {

      # the state partition's filesystem driver, the tun device, and the firewall
      supportedFilesystems = [ stateFs.fsType ];
      kernelModules = [ "tun" ];
      availableKernelModules = nftModules;

      # warp-svc talks to the system bus (it's how it would reach resolved/networkmanager,
      # neither of which exist here; it copes, like it does in cloudflare's container)
      systemd.dbus.enable = true;

      # mount the shared state. pulled in by warp-svc's RequiresMountsFor, and stopped (i.e.
      # unmounted) after warp-svc when the initrd is torn down for the root switch
      systemd.mounts = [
        {
          what = stateFs.device;
          where = stateDir;
          type = stateFs.fsType;
          options = "rw";
        }
      ];

      # like everything else in the initrd, these only get in when listed. NSS (which
      # warp-svc links) loads its crypto modules (libsoftokn3, libfreebl3) with dlopen, which
      # the initrd builder can't see, so its whole lib dir goes in. lsof: warp-svc uses it
      # to look for udp port collisions
      systemd.storePaths = [
        warpSvc
        warpCli
        "${pkgs.nss}/lib"
        "${pkgs.nftables}/bin/nft"
        "${pkgs.lsof}/bin/lsof"
        connectScript
        forwardingScript
      ];
      systemd.extraBin = {
        warp-cli = warpCli;
        nft = "${pkgs.nftables}/bin/nft";
        lsof = "${pkgs.lsof}/bin/lsof";
      };

      systemd.services.warp-svc = {
        description = "Cloudflare WARP daemon, as this host's Mesh node";
        wantedBy = [ "initrd.target" ];
        wants = [ "network-online.target" ];
        after = [
          "network-online.target"
          "dbus.socket"
        ];
        # explicit, though isolating to initrd-switch-root.target would stop it anyway: the
        # running system must never start its warp-svc while this one still holds the state
        conflicts = [ "initrd-switch-root.target" ];
        before = [ "initrd-switch-root.target" ];
        unitConfig.RequiresMountsFor = [ stateDir ];
        serviceConfig = {
          ExecStartPre = forwardingScript;
          ExecStart = warpSvc;
          WorkingDirectory = stateDir;
          RuntimeDirectory = "cloudflare-warp";
          LogsDirectory = "cloudflare-warp";
          Environment = [ "RUST_BACKTRACE=full" ];
          Restart = "always";
          RestartSec = 5;
        };
        # this is a door in: never let the start rate limit park it as failed
        startLimitIntervalSec = 0;
      };

      systemd.services.warp-connect = {
        description = "Enroll and connect this host as a Mesh node, from the initrd";
        wantedBy = [ "initrd.target" ];
        wants = [ "warp-svc.service" ];
        after = [ "warp-svc.service" ];
        # simple, not oneshot, for the same reason as remote-unlock.nix's webhook: a oneshot
        # would hold up the root switch for as long as connecting takes
        serviceConfig = {
          Type = "simple";
          ExecStart = connectScript;
          Restart = "on-failure";
          RestartSec = 30;
        };
      };

    };

  };

}
