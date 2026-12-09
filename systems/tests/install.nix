/**
  End-to-end VM test of the install steps in README.md: nixos-anywhere with its stock kexec installer, and the
  first boot of what it installs, minus cloudflare itself.

  It installs gideon's real config (pointed at the vm's disks) over a machine that is running
  another Linux from the disk that gets wiped. The machines:

    - box: a UEFI machine with two disks. the first one holds a plain NixOS, standing in for
      whatever the machine ran before, and its boot entry comes first in the firmware's
      order. the firmware keeps its nvram across the reboot
    - aux: the operator's workstation plus the lan. it runs a DHCP server with NO dns, which
      hands out leases by client id (like the real router), receives the webhook, and is the
      ssh client for every step

  There is no cloudflare in here, so warp can't enroll or connect, and aux reaches every
  phase on the lan instead of the mesh. The test checks everything on the machine's side of
  that: the token arrives on the mesh partition, and the initrd and the running system both
  run warp from there, one after the other.

  There is no internet either, which changes the command in two ways. The system comes as
  store paths, where README.md gives --flake. And the kexec installer is fetched ahead and
  handed over with --kexec, where nixos-anywhere would download it. It is the same tarball.

  The command also runs in two parts here, the installer first (--phases kexec) and then the
  install against the installer, because a vm can outrun nixos-anywhere's wait for the
  kexec (see step 2 of the test script). README.md gives both parts: the first one for a new
  machine, and the second one for an install that hangs or stops partway.

  What is asserted, in order:
    1. the old system answers root logins with the operator's key
    2. nixos-anywhere kexecs it into the installer, installs onto both disks and reboots. the
       only file it hands over is the machine's ssh host key, made ahead, which the test's
       hosts.sops.yaml is encrypted to: every secret comes from sops, from the first boot on
    3. the firmware boots the installed system first, ahead of the entry the old system left.
       it stops in its initrd and posts its message to the webhook, whose url its initrd read
       from the file the install decrypted next to the initrd's host key
    4. the initrd answers root logins with the host key from sops, and runs warp from the
       mesh partition, where the install decrypted the token to
    5. wrong passphrases don't make the initrd give up, and the right one unlocks it: it
       boots the rest of the way by itself, at the same address
    6. the running system has one pool striped over both disks, encrypted, with the expected
       datasets and mounts, and started warp only after the initrd's had stopped. it kept the
       host key made ahead, its user and root have the password hash from sops, and nix has
       the github token from sops for root and wheel only, not in nix.conf
    7. without that file, the boot loader still installs, and the initrd's webhook sends
       nothing and doesn't fail
    8. the running system refuses a configuration that mounts a dataset its disks don't have

  Run it with:

    nix build .#checks.x86_64-linux.install -L
*/
{
  nixpkgs,
  self,
}:
{
  lib,
  pkgs,
  ...
}:
let

  # throwaway ssh keypair from nixpkgs' own initrd-ssh tests. stands in for the operator's
  # key (tr.pubkey)
  snakeoil = "${nixpkgs}/nixos/tests/initrd-network-ssh";
  pubkey = builtins.readFile "${snakeoil}/id_ed25519.pub";

  passphrase = "supersecret";
  token = "not-a-real-mesh-node-token";

  auxIp = "192.168.1.1";
  hookUrl = "http://${auxIp}:8080/hook";
  mac = "52:54:00:12:01:50";

  # the machine's secrets, the way README.md has them: its ssh host key made ahead, and a
  # hosts.sops.yaml it can decrypt with that key from the start. everything in here is
  # throwaway, made fresh for the test
  secretKeys = [
    "unlock-webhook"
    "warp-connector-gideon"
    "initrd-host-key-gideon"
    "user-password-hash"
    "github-access-token"
  ];
  secrets =
    pkgs.runCommand "install-test-secrets"
      {
        nativeBuildInputs = [
          pkgs.openssh
          pkgs.ssh-to-age
          pkgs.sops
          pkgs.mkpasswd
        ];
      }
      ''
        mkdir -p $out/files/etc/ssh
        ssh-keygen -q -t ed25519 -N "" -C gideon -f $out/files/etc/ssh/ssh_host_ed25519_key
        ssh-keygen -q -t ed25519 -N "" -C gideon-initrd -f $out/initrd_host_key
        mkpasswd -m sha-512 not-a-real-password > $out/password-hash
        {
          echo "unlock-webhook: ${hookUrl}"
          echo "warp-connector-gideon: ${token}"
          echo "user-password-hash: '$(< $out/password-hash)'"
          echo "github-access-token: not-a-real-github-token"
          echo "initrd-host-key-gideon: |"
          sed 's/^/  /' $out/initrd_host_key
        } > plain.yaml
        sops encrypt --input-type yaml --output-type yaml \
          --age "$(ssh-to-age < $out/files/etc/ssh/ssh_host_ed25519_key.pub)" \
          plain.yaml > $out/hosts.sops.yaml
      '';

  # the installer nixos-anywhere downloads when it isn't given one. the two have to match:
  # when nixos-anywhere moves to another release, the test fails until this follows
  kexecRelease = "https://github.com/nix-community/nixos-images/releases/download/nixos-25.05/nixos-kexec-installer-noninteractive-";
  kexec = pkgs.fetchurl {
    url = "${kexecRelease}x86_64-linux.tar.gz";
    hash = "sha256-jAjjRZ8orS18+THqYHVBXvkvW1m6XRWhCsYLCT9MHFI=";
  };

  # what the machine runs before the install: any Linux that takes the operator's key
  before = nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    modules = [
      "${nixpkgs}/nixos/modules/virtualisation/disk-image.nix"
      "${nixpkgs}/nixos/modules/profiles/qemu-guest.nix"
      {
        networking.hostName = "before";
        services.openssh.enable = true;
        users.users.root.openssh.authorizedKeys.keys = [ pubkey ];
        boot.kernelParams = [ "console=ttyS0" ];
        system.stateVersion = lib.trivial.release;
      }
    ];
  };
  beforeImage = "${before.config.system.build.image}/${before.config.image.filePath}";

  # the real gideon, on the vm's hardware
  gideon = self.nixosConfigurations.gideon.extendModules {
    modules = [
      "${nixpkgs}/nixos/modules/profiles/qemu-guest.nix"
      {
        tr.pubkey = lib.mkForce pubkey;
        disko.devices.disk.first.device = lib.mkForce "/dev/disk/by-id/virtio-first";
        disko.devices.disk.second.device = lib.mkForce "/dev/disk/by-id/virtio-second";
        # the test's own sops file instead of the repo's, which this machine can't decrypt.
        # a store path that isn't a nix path, so sops-nix gets it without validating it
        sops.defaultSopsFile = lib.mkForce "${secrets}/hosts.sops.yaml";
        sops.validateSopsFiles = false;
        tr.hostsSopsKeys = lib.mkForce secretKeys;

        # TEST-ONLY: root without tr.password, and the boot on the serial console
        security.sudo.wheelNeedsPassword = false;
        boot.kernelParams = [ "console=ttyS0" ];
      }
    ];
  };
  user = gideon.config.tr.username;

  # no bootindex anywhere: the firmware's own boot order (in efi-vars.fd, which outlives the
  # reboot) decides what boots
  startCommand = lib.concatStringsSep " " [
    "${pkgs.qemu_test}/bin/qemu-kvm"
    "-cpu max -smp 2 -m 4096"
    "-drive if=pflash,format=raw,unit=0,readonly=on,file=${pkgs.OVMF.fd}/FV/OVMF_CODE.fd"
    "-drive if=pflash,format=raw,unit=1,file=efi-vars.fd"
    "-drive file=first.qcow2,if=none,id=first,format=qcow2"
    "-device virtio-blk-pci,drive=first,serial=first"
    "-drive file=second.qcow2,if=none,id=second,format=qcow2"
    "-device virtio-blk-pci,drive=second,serial=second"
    "-netdev vde,id=lan,sock=$QEMU_VDE_SOCKET_1"
    "-device virtio-net-pci,netdev=lan,mac=${mac}"
  ];

  efivar = name: "/sys/firmware/efi/efivars/${name}-8be4df61-93ca-11d2-aa0d-00e098032b8c";

in
{

  name = "install";

  # a wedged phase (say, a machine that never comes back) should fail, not hang
  globalTimeout = 3600;

  nodes.aux =
    { pkgs, ... }:
    {
      networking.firewall.enable = false;
      networking.interfaces.eth1.ipv4.addresses = lib.mkForce [
        {
          address = auxIp;
          prefixLength = 24;
        }
      ];

      # DHCP for the test lan, with dns OFF (port=0) like the real network. nothing is pinned:
      # the initrd and the running system only share an address if they present themselves
      # to the server the same way
      services.dnsmasq = {
        enable = true;
        settings = {
          interface = "eth1";
          bind-dynamic = true;
          dhcp-range = "192.168.1.100,192.168.1.200,12h";
          port = 0;
        };
      };

      # a tiny webhook receiver: logs "<source ip> <body>" per POST
      systemd.services.hookd = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = pkgs.writeScript "hookd" ''
          #!${pkgs.python3}/bin/python3
          from http.server import BaseHTTPRequestHandler, HTTPServer


          class Hook(BaseHTTPRequestHandler):
              def do_POST(self):
                  n = int(self.headers.get("content-length", 0))
                  body = self.rfile.read(n).decode()
                  with open("/tmp/hook.log", "a") as f:
                      f.write(self.client_address[0] + " " + body + "\n")
                  self.send_response(200)
                  self.end_headers()


          HTTPServer(("0.0.0.0", 8080), Hook).serve_forever()
        '';
      };

      environment.systemPackages = [
        pkgs.openssh
        pkgs.nixos-anywhere
      ];

      # every host key in this test is throwaway, and the same address deliberately presents
      # different hosts over its life
      programs.ssh.extraConfig = ''
        Host *
          StrictHostKeyChecking no
          UserKnownHostsFile /dev/null
          ConnectTimeout 10
      '';

      # what nixos-anywhere installs, and the installer it installs from, in aux's store
      environment.etc = {
        "install/system".source = gideon.config.system.build.toplevel;
        "install/disko".source = gideon.config.system.build.diskoScript;
        "install/kexec.tar.gz".source = kexec;
        "install/secrets".source = secrets;
      };

      virtualisation.memorySize = 2048;
    };

  testScript = ''
    import json
    import shlex
    import shutil
    import subprocess

    start_all()
    aux.wait_for_unit("hookd.service")
    aux.wait_for_unit("dnsmasq.service")
    aux.succeed("install -Dm600 ${snakeoil}/id_ed25519 /root/.ssh/id_ed25519")

    # the installer handed over below is the one this nixos-anywhere would download
    aux.succeed("grep -rqF '${kexecRelease}' ${pkgs.nixos-anywhere}")

    def on(user_at, cmd):
        return aux.succeed(f"ssh {user_at} {shlex.quote(cmd)}")

    # the box's addresses, according to the dhcp server
    def leases():
        return aux.succeed("awk '$2 == \"${mac}\" { print $3 }' /var/lib/dnsmasq/dnsmasq.leases").split()

    # ---- 1. a machine running another linux, on the disk that gets wiped ----
    box = create_machine("${startCommand}", name="box")
    machines_qemu.append(box)
    qemu_img = "${pkgs.qemu_test}/bin/qemu-img"
    subprocess.run(
        [qemu_img, "create", "-q", "-f", "qcow2", "-b", "${beforeImage}", "-F", "qcow2", f"{box.state_dir}/first.qcow2", "16G"],
        check=True,
    )
    subprocess.run([qemu_img, "create", "-q", "-f", "qcow2", f"{box.state_dir}/second.qcow2", "4G"], check=True)
    shutil.copyfile("${pkgs.OVMF.fd}/FV/OVMF_VARS.fd", f"{box.state_dir}/efi-vars.fd")
    box.start(allow_reboot=True)

    aux.wait_until_succeeds("test -n \"$(awk '$2 == \"${mac}\"' /var/lib/dnsmasq/dnsmasq.leases)\"", timeout=600)
    old_ip = leases()[0]
    aux.wait_until_succeeds(f"ssh root@{old_ip} true", timeout=300)
    assert on(f"root@{old_ip}", "hostname").strip() == "before"
    # the old system's boot entry, first in the firmware's order (see lib/filesystem/boot.nix
    # for why it takes two installs to get there). the install has to get ahead of it
    on(f"root@{old_ip}", "bootctl install && bootctl install")
    assert "Linux Boot Manager" in on(f"root@{old_ip}", "bootctl status")

    # ---- 2. the install from README.md ----
    aux.succeed("printf %s ${passphrase} > /root/zfs-passphrase")
    # the machine's ssh host key, made ahead, is the only file: everything else comes from sops
    aux.succeed("install -D -m 600 /etc/install/secrets/files/etc/ssh/ssh_host_ed25519_key /root/files/etc/ssh/ssh_host_ed25519_key")
    aux.succeed("install -D -m 644 /etc/install/secrets/files/etc/ssh/ssh_host_ed25519_key.pub /root/files/etc/ssh/ssh_host_ed25519_key.pub")
    install = (
        "nixos-anywhere -i /root/.ssh/id_ed25519"
        " --store-paths /etc/install/disko /etc/install/system"
    )
    # the installer first, with a time limit. after the kexec, nixos-anywhere waits for the
    # machine to drop off the network, and each of its probes gives the machine 10 seconds to
    # answer. a vm can be back in the installer within that, so no probe ever fails and
    # nixos-anywhere waits forever. a kexec phase that runs out of time is that wait, and
    # nothing else, as long as the installer answers afterwards. stdin is /dev/null so that
    # nixos-anywhere's ssh leaves the terminal alone: timeout runs it in the background of
    # this one, where touching the terminal would stop it
    status, _ = aux.execute(
        f"timeout 300 {install} --kexec /etc/install/kexec.tar.gz --phases kexec root@{old_ip} </dev/null >&2"
    )
    assert status in (0, 124), f"the kexec phase failed with status {status}"
    aux.wait_until_succeeds(f"ssh root@{old_ip} grep -q installer /etc/os-release", timeout=300)
    # then the install, against the installer. nixos-anywhere sees where it is and skips the
    # kexec
    aux.succeed(
        f"{install}"
        " --no-substitute-on-destination"
        " --disk-encryption-keys /tmp/zfs.key /root/zfs-passphrase"
        " --extra-files /root/files"
        f" root@{old_ip} >&2"
    )

    # ---- 3. it boots the installed system and asks to be unlocked ----
    aux.wait_until_succeeds("test -s /tmp/hook.log", timeout=600)
    ip, body = aux.succeed("tail -n1 /tmp/hook.log").strip().split(" ", 1)
    print(body)
    # gideon's own message. there is no mesh in here, so it arrives without a mesh ip
    assert json.loads(body)["content"] == ${
      builtins.toJSON (
        builtins.replaceStrings [ "{mesh_ip}" ] [ "<no mesh ip>" ] gideon.config.tr.remoteUnlock.message
      )
    }, body

    # ---- 4. the initrd ----
    aux.wait_until_succeeds(f"ssh root@{ip} true", timeout=120)
    # the initrd and the installed system share :22, and root only gets into the initrd (the
    # installed system has PermitRootLogin no). make sure that's what answered
    on(f"root@{ip}", "test -e /etc/initrd-release")
    # the url came in with the initrd's other secrets, not from the config: the install
    # decrypted it from sops before it put the boot loader in
    assert on(f"root@{ip}", "cat /etc/secrets/initrd/unlock-webhook").strip() == "${hookUrl}"
    # the initrd's host key is the one from sops
    initrd_key = aux.succeed(f"ssh-keyscan -t ed25519 {ip} 2>/dev/null | grep -v '^#'").split()[2]
    assert initrd_key == aux.succeed("ssh-keygen -y -f /etc/install/secrets/initrd_host_key").split()[1]
    # and so is the token, which the install put on the mesh partition
    assert on(f"root@{ip}", "cat /var/lib/cloudflare-warp/connector-token") == "${token}"
    assert on(f"root@{ip}", "systemctl show -p ActiveState --value warp-svc").strip() == "active"
    # no cloudflare, so no registration: the initrd keeps trying to enroll with the token
    assert "MissingRegistration" in on(f"root@{ip}", "warp-cli --accept-tos -j registration show 2>&1 || true")

    # ---- 5. the unlock ----
    # wrong passphrases first, until the prompt has given up once (it takes three). nothing may
    # stop because of that, least of all the mesh, or a typo could lock everyone out.
    # -tt forces a pty so the password agent prompts, and the piped text answers it
    for _ in range(10):
        aux.execute(f"echo wrong | ssh -tt root@{ip} systemd-tty-ask-password-agent --query")
        if int(on(f"root@{ip}", "systemctl show -p NRestarts --value zfs-import-rpool")) > 0:
            break
    else:
        raise AssertionError("the passphrase prompt never started over")
    assert on(f"root@{ip}", "systemctl is-system-running || true").strip() == "starting", "the initrd gave up"
    assert on(f"root@{ip}", "systemctl show -p ActiveState --value warp-svc").strip() == "active"
    # then the right one, with the command from the message. the connection dies right after:
    # that's the initrd tearing down, so ignore the exit code
    aux.execute(f"(echo ${passphrase}; sleep 30) | ssh -tt root@{ip} systemd-tty-ask-password-agent --watch")
    # the running system answers where its initrd did
    aux.wait_until_succeeds(f"ssh ${user}@{ip} true", timeout=600)

    # ---- 6. the installed system ----
    def gideon(cmd):
        return on(f"${user}@{ip}", f"sudo {cmd}")

    assert gideon("hostname").strip() == "gideon"
    assert gideon("hostid").strip() == "${gideon.config.networking.hostId}"
    print(gideon("bootctl status 2>&1 || true"))
    # the firmware booted the first entry in its order: the install's, not the old system's
    boot_order = gideon("od -An -j4 -tx2 ${efivar "BootOrder"}").split()
    boot_current = gideon("od -An -j4 -tx2 ${efivar "BootCurrent"}").split()
    assert boot_current[0] == boot_order[0], f"booted entry {boot_current}, the order is {boot_order}"
    # the initrd's host key is the one from sops, and not the running system's, which is the
    # one made ahead (sshd didn't make another)
    assert gideon("cat /etc/secrets/initrd/ssh_host_ed25519_key.pub").split()[1] == initrd_key
    host_key = aux.succeed("cut -d' ' -f2 /etc/install/secrets/files/etc/ssh/ssh_host_ed25519_key.pub").strip()
    assert gideon("cat /etc/ssh/ssh_host_ed25519_key.pub").split()[1] == host_key
    assert aux.succeed(f"ssh-keyscan -t ed25519 {ip} 2>/dev/null | grep -v '^#'").split()[2] == host_key
    # the password from sops, for both accounts, set when the install created them
    password_hash = aux.succeed("cat /etc/install/secrets/password-hash").strip()
    for account in ["${user}", "root"]:
        assert gideon(f"getent shadow {account}").split(":")[1] == password_hash, account
    # nix reads the github token for root and wheel, and for nobody else
    for who in ["", "-u ${user} "]:
        assert gideon(f"{who}nix config show access-tokens").strip() == "github.com=not-a-real-github-token", who
    assert gideon("stat -c '%U:%G %a' /run/secrets/rendered/nix-access-tokens.conf").strip() == "root:wheel 440"
    assert "github" not in gideon("cat /etc/nix/nix.conf")
    assert gideon("-u nobody nix config show access-tokens").strip() == ""
    # one pool, striped: two top-level vdevs and no mirror/raidz
    vdevs = [l for l in gideon("zpool list -v -H -P rpool").splitlines()[1:] if l.split()[0].startswith("/dev/")]
    assert len(vdevs) == 2, f"expected two vdevs, got {vdevs}"
    assert "mirror" not in gideon("zpool status rpool")
    props = gideon("zfs get -H -o property,value encryption,keylocation,keystatus rpool")
    assert "encryption\taes-256-gcm" in props and "keylocation\tprompt" in props, props
    for mountpoint, source in [
        ("/", "rpool/root/nixos"),
        ("/config", "rpool/config"),
        ("/unsafe", "rpool/unsafe"),
        ("/boot", "/dev/vda1"),
        ("/var/lib/cloudflare-warp", "/dev/vda2"),
    ]:
        assert gideon(f"findmnt -no SOURCE {mountpoint}").strip() == source, mountpoint
    # warp: from the same partition as the initrd's, token included, and only once the
    # initrd's had stopped
    assert gideon("cat /var/lib/cloudflare-warp/connector-token") == "${token}"
    assert gideon("stat -c %a /var/lib/cloudflare-warp/connector-token").strip() == "600"
    assert gideon("systemctl show -p ActiveState --value cloudflare-warp").strip() == "active"
    def monotonic(line):
        return float(line.split("]")[0].strip("[ "))
    journal = gideon("journalctl -b --no-pager -o short-monotonic -u warp-svc -u cloudflare-warp").splitlines()
    initrd_stopped = [monotonic(l) for l in journal if "Stopped Cloudflare WARP daemon, as this host's Mesh node" in l]
    stage2_started = [monotonic(l) for l in journal if "Started Cloudflare Zero Trust Client Daemon" in l]
    assert initrd_stopped and stage2_started, f"missing warp start/stop in the journal: {journal}"
    assert initrd_stopped[0] < stage2_started[0], "the running system's warp started before the initrd's had stopped"

    # ---- 7. no webhook url ----
    # the boot loader appends the whole directory, so a host without the file (one whose sops
    # secret isn't there yet) still installs its boot loader, and with it a nixos-rebuild switch
    gideon("mv /etc/secrets/initrd/unlock-webhook /root/unlock-webhook")
    gideon("/run/current-system/bin/switch-to-configuration boot")
    gideon("mv /root/unlock-webhook /etc/secrets/initrd/unlock-webhook")
    # and an initrd without the file sends nothing, and says so. aux has no such file
    hooks = aux.succeed("wc -l < /tmp/hook.log")
    out = aux.succeed("${gideon.config.boot.initrd.systemd.services.unlock-webhook.serviceConfig.ExecStart} 2>&1")
    assert "no webhook configured" in out, out
    assert aux.succeed("wc -l < /tmp/hook.log") == hooks

    # ---- 8. a configuration the disks can't satisfy ----
    # activating a configuration that mounts a dataset this machine doesn't have would drop it
    # into emergency mode, off ssh and off the mesh, so the switch has to be refused before it
    # starts. taking a dataset away from this configuration stands in for one
    check = "/run/current-system/bin/switch-to-configuration check"
    gideon(check)
    gideon("umount /unsafe")
    gideon("zfs rename rpool/unsafe rpool/elsewhere")
    refusal = aux.fail(f"ssh ${user}@{ip} sudo {check} 2>&1")
    assert "this rebuild wants to mount rpool/unsafe at /unsafe" in refusal, refusal
  '';

}
