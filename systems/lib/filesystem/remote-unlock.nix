/**
  This module provides remote unlocking of the encrypted ZFS root (tr.remoteUnlock).

  The boot flow it implements:

    poweron
      -> systemd-based initrd starts (boot.nix already enables boot.initrd.systemd)
      -> initrd brings up ethernet via DHCP
      -> initrd starts an ssh server on port 22
      -> initrd POSTs the machine's message (tr.remoteUnlock.message) to its webhook, with the
         machine's mesh IP filled in
      -> the operator unlocks it from any device on the mesh, typing the passphrase into:
         ssh -tt -o HostKeyAlias=<host>-initrd root@<mesh ip> systemd-tty-ask-password-agent --watch
      -> zfs imports/unlocks, the initrd tears everything down, stage 2 boots normally

  THE MESH comes from lib/programs/essential/warp/initrd.nix, which runs the warp client in
  the initrd as the same Mesh node (same registration, same IP) as the running system. so
  from any device on the mesh, the initrd is reachable at the host's usual mesh IP. without
  that module, the initrd is only reachable on its lan, e.g. through another machine there
  (ssh -J <a host on the same lan> root@<the host's lan ip>).

  THE INITRD'S HOST KEY is a dedicated one, at /etc/secrets/initrd/ssh_host_ed25519_key. it is
  intentionally NOT the real system's host key: everything the initrd needs is appended to the
  initrd image on the UNENCRYPTED /boot partition, so this key must be considered less
  trustworthy than the real one. it lives on the encrypted root, and nixos-rebuild reads it
  from there (while the system is up and unlocked) whenever it regenerates /boot.

  the key comes from sops, the initrd-host-key-<host> key of secrets/hosts.sops.yaml, so a
  reinstall keeps it, and with it everyone's known_hosts entry for <host>-initrd. every host
  with this module needs it (without it, it fails to evaluate, and the message says how to make
  it). sops-nix decrypts it at activation and an activation script puts it in place as a real
  file, like the webhook below. during an install that's just before the boot loader goes in:
  the machine's own host key is made ahead and is in .sops.yaml (README.md, Installing a machine), so it can decrypt.
  a running machine gets a changed key in its initrd at the next boot loader install, like the
  webhook. nothing generates a key any more: when the secret doesn't decrypt, the key in place
  stays, and a machine that never had one fails its boot loader install, loudly, instead of
  booting an initrd that answers with a key nobody can check.

  the initrd and the running system answer at the same address and port with different host
  keys. HostKeyAlias makes ssh file the initrd's key under a name of its own, so neither key
  ever looks like a changed one.

  THE WEBHOOK URL is a secret (anyone holding a discord webhook url can post as it), so it
  stays out of the config and the nix store. it lives next to the host key, in
  /etc/secrets/initrd/unlock-webhook, and goes into the initrd the same way. the whole
  /etc/secrets/initrd directory is appended, not that one file, because the boot loader install
  fails outright on a secret file that doesn't exist, and with it the whole `nixos-rebuild
  switch`, before activation could ever create it. the directory exists wherever the host key
  does, so a missing webhook file is never fatal: the initrd logs "no webhook configured" and
  boots as usual. booting never depends on the webhook.

  the file comes from the `unlock-webhook` key of secrets/hosts.sops.yaml, which every host that
  unlocks remotely needs (without it, it fails to evaluate, and the message says how to add it).
  sops-nix decrypts it at activation and an activation script copies it into place. when it
  doesn't decrypt, the file stays as it was. a new machine decrypts it during its install, before
  the boot loader goes in, since its host key is made ahead (README.md, Installing a machine). like the host key, the copy in the initrd is on the unencrypted /boot.
  nixos-rebuild switch installs the boot loader BEFORE it activates, so a new or changed url
  reaches /boot only with the next boot loader install. deploys run `nixos-rebuild test` before
  `switch`, so they never see that gap. by hand: `nixos-rebuild test`, then `switch`
*/
{
  lib,
  config,
  options,
  pkgs,
  ...
}:
let

  # previously we were using 22 for the encrypted system and 2222 for the initrd to prevent IT IS POSSIBLE THAT SOMEONE IS DOING SOMETHING NASTY! but it turns out you can just include multiple SSH host keys for a single host in ~/.ssh/authorized_keys, so its ok.
  unlockPort = 22;

  # everything in here is appended to the initrd, at the same path
  secretsDir = "/etc/secrets/initrd";
  hostKeyPath = "${secretsDir}/ssh_host_ed25519_key";
  webhookPath = "${secretsDir}/unlock-webhook";

  cfg = config.tr.remoteUnlock;

  hostKeySecret = "initrd-host-key-${config.host.name}";

  # the webhook ping. the body is discord-style json ({"content": ...}) because the webhook in
  # use is discord's; most webhook services (slack with a shim, ntfy in json mode, etc) can
  # digest this shape or be adapted here
  webhookScript = pkgs.writeShellScript "unlock-webhook" ''
    # see the doc comment. no url, no message, and nothing else changes
    url=""
    [[ -r ${webhookPath} ]] && read -r url <${webhookPath}
    if [[ -z "$url" ]]; then
      echo "no webhook configured (${webhookPath} is missing or empty), not sending anything"
      exit 0
    fi

    ${lib.optionalString (config.tr.warp.initrd.enable or false) ''
      # the mesh ip only exists once warp has connected (and, on a first boot, enrolled). wait
      # for it, but not forever: with the mesh down, the message is still worth sending
      for _ in {1..90}; do
        [[ -n "$(ip -4 -o addr show dev CloudflareWARP 2>/dev/null)" ]] && break
        sleep 1
      done
    ''}
    # "7: CloudflareWARP    inet 100.96.0.9/32 scope global CloudflareWARP ..."
    read -r _ _ _ mesh _ <<<"$(ip -4 -o addr show dev CloudflareWARP 2>/dev/null)"
    mesh="''${mesh%/*}"
    [[ -n "$mesh" ]] || mesh="<no mesh ip>"

    # the message was turned into json at build time, so only the placeholder is left to fill
    body=${lib.escapeShellArg (builtins.toJSON { content = cfg.message; })}
    body="''${body//'{mesh_ip}'/$mesh}"

    # in the journal too, for whoever is logged in to the initrd: journalctl -u unlock-webhook
    echo "$body"

    # keep retrying for ~5 minutes: a missed notification means nobody knows the machine is
    # sitting at the prompt
    ${pkgs.curl}/bin/curl \
      --silent --show-error --fail \
      --cacert /etc/ssl/certs/ca-certificates.crt \
      --retry 60 --retry-delay 5 --retry-connrefused --retry-all-errors \
      --header "Content-Type: application/json" \
      --data "$body" \
      "$url"
  '';

in
{

  options.tr.remoteUnlock = {

    enable = lib.mkEnableOption "unlocking the encrypted ZFS root over ssh, from the initrd";

    pool = lib.mkOption {
      type = lib.types.str;
      example = "rpool";
      description = "The encrypted ZFS pool the initrd asks the passphrase for, as the machine's disk-config.nix names it.";
    };

    message = lib.mkOption {
      type = lib.types.str;
      example = "gideon is waiting for its ZFS passphrase. Unlock it with: ssh -tt -o HostKeyAlias=gideon-initrd root@{mesh_ip} systemd-tty-ask-password-agent --watch";
      description = ''
        The message the webhook gets. `{mesh_ip}` in it is replaced by the machine's mesh IP,
        or by `<no mesh ip>` when the initrd has none: without tr.warp.initrd, or when the mesh
        isn't up after 90 seconds.
      '';
    };

  };

  imports = [
    (lib.mkRemovedOptionModule [ "tr" "remoteUnlock" "webhookUrl" ]
      "The webhook URL is a secret, and lives in /etc/secrets/initrd/unlock-webhook now. See lib/filesystem/remote-unlock.nix."
    )
  ];

  config = lib.mkIf cfg.enable {

    # ==================== STAGE 1 NETWORKING ====================

    # bring up networking inside the initrd. because boot.nix enables the systemd
    # initrd, this uses systemd-networkd in stage 1 rather than the old scripted setup
    boot.initrd.network.enable = true;
    boot.initrd.systemd.network.enable = true;

    # DHCP on any ethernet interface. wifi is not usable this early (no wpa_supplicant
    # in the initrd), so these machines need a cable for remote unlock to work
    boot.initrd.systemd.network.networks."10-unlock-wan" = {
      matchConfig.Name = "en* eth*";
      networkConfig.DHCP = "yes";
      # the router hands out leases by DHCP client id. networkd's default one comes from the
      # machine-id, and the initrd doesn't have the running system's, so the initrd would land
      # on another address than the running system. networkmanager sends the mac, and so does
      # this, so both get the same lease
      dhcpV4Config.ClientIdentifier = "mac";
    };

    # one cable is enough: don't hold the network back for ports with nothing plugged in
    boot.initrd.systemd.network.wait-online.anyInterface = true;

    # the initrd only contains kernel modules explicitly listed for it, and
    # nixos-generate-config frequently MISSES ethernet drivers (an installer loads them
    # by itself, so nothing flags the omission until the initrd can't get a link).
    # these cover common intel/realtek NICs. check a machine's with `lspci -k | grep -A3 Ethernet`:
    # if its "Kernel driver in use" isn't here, it goes in that machine's own
    # hardware-configuration.nix, not in this list
    boot.initrd.availableKernelModules = [
      "e1000e"
      "igb"
      "igc"
      "r8169"
    ];

    # there is no systemd-resolved in stage 1, and the LAN these machines sit on has
    # no DNS configured at all (DHCP hands out nothing usable), so the initrd MUST
    # bring its own resolvers. static resolv.conf pointed at cloudflare, matching what
    # the full system uses (drivers/network.nix sets the same servers with nm dns=none)
    boot.initrd.systemd.contents."/etc/resolv.conf".text = ''
      nameserver 1.1.1.1
      nameserver 1.0.0.1
    '';

    # CA bundle for TLS: curl needs it for the webhook. the initrd has no /etc/ssl of its own
    boot.initrd.systemd.contents."/etc/ssl/certs/ca-certificates.crt".source =
      "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";

    # the initrd has no /etc/hosts, so the name "localhost" doesn't resolve: the only
    # nameserver is cloudflare, which (rightly) won't answer for it. daemons that bind to
    # "localhost" then fail to start, so give the initrd a minimal hosts file
    boot.initrd.systemd.contents."/etc/hosts".text = ''
      127.0.0.1 localhost
      ::1 localhost
    '';

    # ==================== STAGE 1 SSH ====================

    # the ssh server the unlock goes through. logins are root: there are no other users in
    # an initrd
    boot.initrd.network.ssh = {
      enable = true;
      port = unlockPort;
      # out of the nix store: the bootloader installer appends it to the initrd image at
      # nixos-rebuild time (and again below, with the rest of its directory)
      hostKeys = [ hostKeyPath ];
      # the same key that logs in to the running system
      authorizedKeys = [ config.tr.pubkey ];
    };

    # see the doc comment. the key from sops replaces the one in place only when they differ,
    # and the .pub (for checking it) always matches the key
    sops.secrets.${hostKeySecret} = { };
    system.activationScripts.initrd-ssh-host-key = {
      deps = [ "setupSecrets" ];
      text = ''
        (umask 077 && mkdir -p ${dirOf hostKeyPath})
        key=${config.sops.secrets.${hostKeySecret}.path}
        if [ ! -s "$key" ]; then
          echo "warning: no ${hostKeySecret} secret, keeping ${hostKeyPath} as it is" >&2
        elif ! ${pkgs.diffutils}/bin/cmp -s "$key" ${hostKeyPath}; then
          install -m 600 "$key" ${hostKeyPath}
          ${pkgs.openssh}/bin/ssh-keygen -y -f ${hostKeyPath} > ${hostKeyPath}.pub
        fi
      '';
    };

    # the webhook url, and whatever else is in the host key's directory, at the same path in the
    # initrd. see the doc comment for why it's the directory. "/." makes cp copy what's in it
    # into the initrd's copy
    boot.initrd.secrets."${secretsDir}" = "${secretsDir}/.";

    # sops-nix's own path for a secret is a symlink into /run/secrets.d, which the boot loader
    # would copy as a link to nothing. the initrd needs the url itself. when the secret is
    # missing (say it didn't decrypt), the last copy stays
    assertions = [
      {
        assertion = lib.elem hostKeySecret config.tr.hostsSopsKeys;
        message = ''
          ${config.host.name} unlocks remotely (tr.remoteUnlock), so secrets/hosts.sops.yaml needs the
          ssh host key its initrd answers with, as ${hostKeySecret}. make it and add it, from
          systems/ (the one-time sops setup is in infra/README.md):

            ssh-keygen -q -t ed25519 -N "" -C ${config.host.name}-initrd -f /tmp/initrd_key
            sops set secrets/hosts.sops.yaml '["${hostKeySecret}"]' "$(jq -Rs . < /tmp/initrd_key)"
            rm /tmp/initrd_key /tmp/initrd_key.pub
            git add secrets/hosts.sops.yaml

          an installed ${config.host.name} answers with the new key after its next deploy: run
          `ssh-keygen -R ${config.host.name}-initrd` before the next unlock
        '';
      }
      {
        assertion = lib.elem "unlock-webhook" config.tr.hostsSopsKeys;
        message = ''
          ${config.host.name} unlocks remotely (tr.remoteUnlock), so secrets/hosts.sops.yaml needs the
          webhook url its initrd posts to, as unlock-webhook. add it, from systems/ (the one-time
          sops setup is in infra/README.md):

            sops set secrets/hosts.sops.yaml '["unlock-webhook"]' "\"$(read -rsp 'url: ' u; echo "$u")\""
            git add secrets/hosts.sops.yaml
        '';
      }
    ];
    sops.secrets.unlock-webhook = { };
    system.activationScripts.unlock-webhook = {
      deps = [
        "setupSecrets"
        "initrd-ssh-host-key"
      ];
      text = ''
        if [ -s ${config.sops.secrets.unlock-webhook.path} ]; then
          install -m 600 ${config.sops.secrets.unlock-webhook.path} ${webhookPath}
        else
          echo "warning: no unlock-webhook secret, keeping ${webhookPath} as it is" >&2
        fi
      '';
    };

    # the initrd only contains store paths that something explicitly requests. unit
    # files do NOT pull in what their ExecStart lines mention, and the initrd builder
    # follows ELF library deps and symlinks, NOT textual nix references, so a shell
    # script does not bring along the binaries it calls either. everything must be
    # listed here explicitly, or the services die in stage 1 with "No such file or
    # directory" (tests/install.nix guards this)
    boot.initrd.systemd.storePaths = [
      webhookScript
      "${pkgs.curl}/bin/curl"
    ];

    # the stage 1 environment is extremely bare: it doesn't even have `ip`. the webhook
    # needs it, and so does anyone looking at the network from inside a stuck initrd
    boot.initrd.systemd.extraBin.ip = "${pkgs.iproute2}/bin/ip";

    # ==================== NOTIFICATION ====================

    # fire the webhook once the network is up
    boot.initrd.systemd.services.unlock-webhook = {
      description = "Notify webhook that this machine is waiting to be unlocked";
      wantedBy = [ "initrd.target" ];
      wants = [ "network-online.target" ];
      # the url is one of the appended secrets, copied into place by initrd-nixos-copy-secrets
      after = [
        "network-online.target"
        "initrd-nixos-copy-secrets.service"
      ];
      serviceConfig = {
        # simple, NOT oneshot: a oneshot's job only completes when the script exits,
        # and jobs wanted by initrd.target must complete before the root switch can
        # happen, so an unreachable webhook endpoint would add its entire ~5 minute
        # retry window to every boot, even after a successful unlock. simple counts as
        # complete the moment the script is spawned, so the retries never hold anything up
        Type = "simple";
        ExecStart = webhookScript;
      };
    };

    # ==================== THE UNLOCK ITSELF ====================

    # make stage 1 stop and ask for the encryption passphrase of any encrypted pool
    # instead of failing the import (this is the default; set explicitly for clarity).
    # with the systemd initrd, the zfs import unit asks via systemd-ask-password, which
    # systemd-tty-ask-password-agent answers from the ssh session (--watch: it keeps asking
    # after a wrong passphrase). once the right one is in, the import unit unblocks and boot
    # continues. at that point the initrd (including
    # this sshd) is torn down, so the ssh session dropping right after unlocking is expected
    # and correct
    boot.zfs.requestEncryptionCredentials = true;

    # a wrong passphrase must never lock anyone out. left alone, the prompt gives up after
    # three tries and the initrd drops into emergency mode, which stops nearly everything
    # else in it, the mesh included. on a machine that is only reachable over the mesh, the
    # only way back from there is a power cycle. so the import starts over instead, without
    # ever counting as failed (RestartMode=direct), and asks again for as long as it takes
    boot.initrd.systemd.services."zfs-import-${cfg.pool}" = {
      serviceConfig.Restart = "on-failure";
      serviceConfig.RestartMode = "direct";
      unitConfig.StartLimitIntervalSec = 0;
    };

  };

}
