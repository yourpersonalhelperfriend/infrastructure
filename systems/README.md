# systems

This is the NixOS flake for my machines. Each machine's config is in `impl/<host>`, the modules they
share are in `lib/`, the secrets are in [secrets](secrets/README.md) (encrypted with sops), and the
deploys from GitHub Actions are in [infra](infra/README.md). Only gideon is in `flake.nix` for now.

Run the commands here from `systems/`, unless they say otherwise.

## Changing a machine

Commit your change and merge it to main. The deploy workflow then rebuilds every host whose system
the merge changes ([infra/README.md](infra/README.md) says how).

To rebuild a machine by hand, over the mesh, run `test` first and then `switch`:

```bash
nix run --inputs-from . nixpkgs#nixos-rebuild-ng -- test --flake .#gideon \
  --target-host thomas@<the mesh IP> --build-host thomas@<the mesh IP> --sudo --ask-sudo-password
nix run --inputs-from . nixpkgs#nixos-rebuild-ng -- switch --flake .#gideon \
  --target-host thomas@<the mesh IP> --build-host thomas@<the mesh IP> --sudo --ask-sudo-password
```

`test` activates the new system but leaves the boot default alone, so if it breaks ssh, a reboot
brings back the old one. It matters on a machine that unlocks remotely too, because `switch` installs
the boot loader before it activates: a changed webhook or initrd key only reaches `/boot` if an
activation came first (see `lib/filesystem/remote-unlock.nix`).

To update the lockfile, run `nix flake update --flake .`.

## Installing a machine

A single nixos-anywhere command installs NixOS over SSH on any machine defined in this flake.
It replaces the machine's current Linux system and sets up:

- An encrypted ZFS pool across the machine's disks. The layout comes from
  `disko.devices` in its `hardware-configuration.nix`
  ([gideon's](impl/gideon/hardware-configuration.nix)).
- Remote unlocking at every boot. The initrd, an early boot environment, waits for the ZFS
  passphrase and sends you the unlock command on Discord
  ([lib/filesystem/remote-unlock.nix](lib/filesystem/remote-unlock.nix)).
- Mesh access from the first boot. The initrd and the running system share a mesh IP, so
  you use the same address to unlock the machine and connect after it starts
  ([lib/programs/essential/warp](lib/programs/essential/warp)).
- Its secrets from sops, decrypted with its own ssh host key, which you make before the install.
- Deploys from GitHub Actions, once you've given it a tunnel (see [Afterwards](#afterwards)).

Run the preparation and installation commands from `systems/` on your workstation.

Installation erases everything on the machine's disks. Back up anything you need to keep
before starting.

If this is the first machine you set up with sops, do the one-time setup in
[infra/README.md](infra/README.md) first (steps 0 to 6). That gives you your age key, `.sops.yaml`
and the keys that every machine shares.

### What you need

#### 1. Check the machine

You need a machine running any x86_64 Linux, booted in UEFI mode, with SSH access as root or
a user with sudo.

Use its LAN address for installation. nixos-anywhere uses kexec to start its own installer
in memory, replacing the running system. It then reconnects at the same address. The LAN
address still works at this point; the machine's mesh IP doesn't, because the installer
isn't on the mesh. The address has to be static too, or else DHCP might give the machine a
different one during the install.

If your workstation isn't on that LAN, set `JUMP` to a machine you can reach that is on the
LAN, such as another mesh node. The commands below will connect through it. An `ssh` alias
or `NIX_SSHOPTS` won't configure this connection: nixos-anywhere ignores them because it
calls `ssh` and sets `NIX_SSHOPTS` itself.

```bash
# The hostname of the machine (must match what's in the flake!)
HOST=gideon
```

```bash
# The machine's IP (this can't be ephemeral, it must stay across reboots!!!)
TARGET=thomas@192.168.88.252
```

```bash
# leave this empty if you can access the machine directly, otherwise add your ProxyJump
JUMP=
# JUMP=thomas@100.96.0.8

ssh ${JUMP:+-J "$JUMP"} "$TARGET" 'uname -m; test -d /sys/firmware/efi && echo uefi'
```

Confirm that the check prints both `x86_64` and `uefi`.

#### 2. Set up the machine's config

Each machine needs `impl/$HOST/default.nix`, `impl/$HOST/hardware-configuration.nix`, and an
entry in [flake.nix](flake.nix). If the machine is already in the flake, these are in place;
skip to preparation step 3.

For a new machine, copy the two config files from [impl/gideon](impl/gideon), then update:

- `host.name` in `default.nix` to the machine's name.
- `host.id` in `default.nix` to an 8-digit hexadecimal value. Generate it once with:
  `head -c4 /dev/urandom | od -A none -t x4`.
- `tr.deployTarget` in `default.nix`: set `tunnelId = null` (the machine gets its own tunnel
  after the install) and keep `authorizedKeys`, since one deploy key logs in to every host.
  `hostKey` comes in step 3.
- Each `device` under `disko.devices` in `hardware-configuration.nix` to the matching disk's
  path by ID. Find the disk IDs with:

    ```bash
    ssh ${JUMP:+-J "$JUMP"} "$TARGET" 'lsblk -do NAME,SIZE,MODEL,SERIAL; ls -l /dev/disk/by-id | grep -v -- -part'
    ```

    gideon has two disks. If this machine has only one, remove `disk.second`.

Add the machine to [flake.nix](flake.nix), then run `git add impl/$HOST flake.nix`. The flake
can only use files tracked by Git.

Next, replace gideon's hardware settings with the machine's own. In
`hardware-configuration.nix`, update the `boot.*`, `nixpkgs.hostPlatform`, and `hardware.cpu.*`
lines using the output from the appropriate command below. Keep gideon's `imports`.

- On a machine already running NixOS, read its hardware settings directly:

    ```bash
    ssh ${JUMP:+-J "$JUMP"} "$TARGET" nixos-generate-config --show-hardware-config --no-filesystems
    ```

- Other Linux systems don't have that command. Start the installer, then read the hardware
  settings from there:

    ```bash
    nix run --inputs-from . nixpkgs#nixos-anywhere -- \
      --flake ".#$HOST" \
      --phases kexec \
      ${JUMP:+--ssh-option "ProxyJump=$JUMP"} \
      "$TARGET"

    TARGET=root@${TARGET#*@}
    ssh ${JUMP:+-J "$JUMP"} -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no \
      "$TARGET" nixos-generate-config --show-hardware-config --no-filesystems
    ```

    The installer now runs in memory and accepts connections as `root` at the same address.
    It stays running until installation reboots the machine. The disks haven't changed.
    Each installer session has a new SSH host key, so the second command disables the host
    key check.

#### 3. Give the machine its identity and secrets

The machine's SSH host key is its identity. sops encrypts the hosts' secrets to it, and deploys
pin it (`tr.deployTarget.hostKey`). Make it here, before the install, so that the machine can
decrypt its secrets from its very first boot. Installation copies everything in `$FILES` onto
the machine, keeping the same paths:

```bash
FILES=$(mktemp -d)
install -d -m 755 "$FILES/etc/ssh"
ssh-keygen -q -t ed25519 -N "" -C "$HOST" -f "$FILES/etc/ssh/ssh_host_ed25519_key"
```

`ssh-keygen` makes the private half mode 600 and the `.pub` 644, which is what sshd wants. sshd
only makes a host key when there is none, so the machine keeps this one. Save the private half
so that a reinstall can keep it too: in your password manager, or in `infra.sops.yaml`, which
only you can read. OpenTofu reads every key of that file, so a copy also ends up in its state
(encrypted with `state_key`, in R2):

```bash
sops set secrets/infra.sops.yaml "[\"host-key-$HOST\"]" "$(jq -Rs . < "$FILES/etc/ssh/ssh_host_ed25519_key")"
```

Keeping it means the same machine is the same host to everything after a reinstall: its age key
in `.sops.yaml`, its `hostKey` pin, and every `known_hosts`. The cost is that a copy of the key
lives off the machine, and whoever has your age key (or your password manager) can pose as the
machine. That's no more than they have already, since the same key opens every secret in
`hosts.sops.yaml`. If you'd rather have a fresh key each time, don't save it, and repeat this
step at every reinstall.

Let the machine read `secrets/hosts.sops.yaml`. Its age key comes from the public half:

```bash
nix run nixpkgs#ssh-to-age -- < "$FILES/etc/ssh/ssh_host_ed25519_key.pub"
```

Add it to `.sops.yaml` at the repo root (see [infra/README.md](infra/README.md)), then
re-encrypt the file to it with `sops updatekeys secrets/hosts.sops.yaml`. For deploys, set
`tr.deployTarget.hostKey` in `impl/$HOST/default.nix` to the `.pub` without its comment.

Then add the machine's own secrets to `secrets/hosts.sops.yaml`. All three are required. Without
the first two the machine's config doesn't evaluate (the error says what to run), and without the
third OpenTofu can't make its tunnel. [secrets/README.md](secrets/README.md) lists every key.

- `warp-connector-$HOST`: open Networks → Mesh in the Zero Trust dashboard, create a node named
  after the machine, and add its token. The install puts the token on the small, unencrypted
  `mesh` partition, where the machine uses it to enroll on its first boot.

  ```bash
  sops set secrets/hosts.sops.yaml "[\"warp-connector-$HOST\"]" "\"$(read -rsp 'token: ' t; echo "$t")\""
  ```

- `initrd-host-key-$HOST`: the ssh host key the initrd answers with, made here too, so that a
  reinstall keeps your `$HOST-initrd` entry in `known_hosts`:

  ```bash
  ssh-keygen -q -t ed25519 -N "" -C "$HOST-initrd" -f /tmp/initrd_key
  sops set secrets/hosts.sops.yaml "[\"initrd-host-key-$HOST\"]" "$(jq -Rs . < /tmp/initrd_key)"
  rm /tmp/initrd_key /tmp/initrd_key.pub
  ```

- `tunnel-$HOST`: the secret of the machine's tunnel. OpenTofu makes the tunnel with it, and the
  machine's cloudflared logs in with it:

  ```bash
  sops set secrets/hosts.sops.yaml "[\"tunnel-$HOST\"]" "\"$(openssl rand -base64 32)\""
  ```

`unlock-webhook`, `user-password-hash` and `github-access-token` are shared by all the
machines, so they're there already (the one-time setup in [infra/README.md](infra/README.md)
adds them). Run `git add ../.sops.yaml secrets`.

#### 4. Choose a passphrase

Choose a passphrase and save it in your password manager. You must enter it at every boot,
and you cannot regain access without it. Enter it twice to check for typos:

```bash
read -rsp 'ZFS passphrase: ' PASSPHRASE; echo
read -rsp 'once more: ' AGAIN; echo
[ "$PASSPHRASE" = "$AGAIN" ] && echo same || echo "they differ, start over"
```

### Install

First, build the system on your workstation. Fix any build errors before continuing. So
far, the machine is unchanged unless you started the installer in preparation step 2.

```bash
nix build --no-link ".#nixosConfigurations.$HOST.config.system.build.toplevel"
```

Then install it:

```bash
nix run --inputs-from . nixpkgs#nixos-anywhere -- \
  --flake ".#$HOST" \
  ${JUMP:+--ssh-option "ProxyJump=$JUMP"} \
  --disk-encryption-keys /tmp/zfs.key <(printf %s "$PASSPHRASE") \
  --extra-files "$FILES" \
  "$TARGET"
```

Leave out `--generate-hardware-config`: it would overwrite
`impl/$HOST/hardware-configuration.nix`, including the disk layout.

If the user in `$TARGET` isn't root, the command asks for their sudo password once. The
installation then:

1. Downloads and starts the installer, replacing the old system in memory. You can connect
   to it at the same address as `root`, using the SSH keys from your original login. This
   step is skipped if the installer is already running.
2. Erases the disks listed in `impl/$HOST/hardware-configuration.nix` and creates the ZFS
   pool, encrypted with your passphrase.
3. Copies the system and `$FILES` onto the disks, and activates it once. The machine
   decrypts its secrets from sops with the host key from `$FILES`, sets up the accounts with
   the password hash, puts the Mesh node token on the `mesh` partition, and takes the
   initrd's SSH host key from sops. Then it installs the boot loader.
4. Exports the pool and reboots.

The old system remains on disk until step 2. When installation finishes, the command prints
`### Done! ###` as the machine reboots.

### Unlock

A couple of minutes after the reboot, you should get a Discord message like this:

> gideon is locked. Unlock it with:
>
> ```bash
> ssh -tt -o HostKeyAlias=gideon-initrd root@100.96.0.9 systemd-tty-ask-password-agent --watch
> ```

Run that command and enter your passphrase. An incorrect passphrase brings up the prompt
again. When you enter the correct one, the initrd shuts down its network and the SSH session
disconnects. The installed system then starts. You'll follow this process at every boot.

The machine's message is set by `tr.remoteUnlock.message` in `impl/$HOST/default.nix`. The
webhook it goes to is the `unlock-webhook` key of `secrets/hosts.sops.yaml`. The machine
decrypts it with its own host key when it activates (so the key has to be in `.sops.yaml`, see
step 3), and adds it to its initrd at the next boot loader install. A new machine decrypts it
during the install, just before the boot loader goes in, so its first boot already sends the
message. If the secret didn't decrypt (because the host key wasn't in `.sops.yaml` yet), the
initrd logs "no webhook configured" and sends nothing, but unlocking works the same.
`{mesh_ip}` is filled in with the mesh IP assigned to the initrd when it enrolls, just before
it sends the message. The machine keeps that address until it is reinstalled (see
[Reinstalling](#reinstalling)).

If you see `<no mesh ip>`, the mesh wasn't ready in time. Unlock using the machine's LAN
address instead. Add `-J "$JUMP"` to the command if you set `JUMP`, then follow
[the troubleshooting steps](#the-message-has-no-mesh-ip).

The initrd and the running system share an address but have different SSH host keys. You
connect to the initrd as `root` and the running system as `thomas`. `HostKeyAlias` saves the
initrd's key under its own name so SSH doesn't confuse the two.

### Afterwards

Connect to the installed machine over the mesh, then check its registration and ZFS pool:

```bash
ssh thomas@<the mesh IP>
warp-cli --accept-tos registration show     # the node from step 3
zpool status rpool                          # one vdev per disk
```

The Zero Trust dashboard should list the machine once. Back on your workstation, commit
`impl/$HOST`, `flake.nix`, `../.sops.yaml` and `secrets`. `$FILES` holds the machine's private
host key, so once you've saved that (step 3), remove it with `rm -r "$FILES"`.

To let GitHub Actions deploy it, give it its tunnel. `nix run .#infra-apply` makes the tunnel,
its DNS name and its Access app, and prints `tunnel_ids`. Set the machine's `tr.deployTarget.tunnelId`
to its id, deploy that change by hand (`test`, then `switch`, as in
[Changing a machine](#changing-a-machine)), and then merge it. Until it has a `tunnelId`, deploys
skip it. Steps 7 and 8 of [infra/README.md](infra/README.md) go through the same thing for the
first host.

To apply future changes, see [Changing a machine](#changing-a-machine).

### Reinstalling

To reinstall, run the same procedure against the machine's installed system. This restores
the machine to exactly what its config describes, including the disks, without anyone
needing to be there. It erases all data, including `/config` and `/unsafe`. Back up anything
you need to keep first.

In preparation step 1, use `thomas@<the machine's LAN address>` for `$TARGET`. In preparation
step 3, put the host key you saved back instead of making a new one (from sops here; from your
password manager the same way). `.sops.yaml` and `hostKey` have it already, and so does
`hosts.sops.yaml` with the machine's other keys:

```bash
FILES=$(mktemp -d)
install -d -m 755 "$FILES/etc/ssh"
(umask 077 && sops -d --extract "[\"host-key-$HOST\"]" secrets/infra.sops.yaml > "$FILES/etc/ssh/ssh_host_ed25519_key")
ssh-keygen -y -f "$FILES/etc/ssh/ssh_host_ed25519_key" > "$FILES/etc/ssh/ssh_host_ed25519_key.pub"
```

And copy the existing mesh registration from the running system instead of creating a new
node:

```bash
mkdir -p "$FILES/var/lib/cloudflare-warp"
read -rsp 'sudo password: ' SUDO_PASSWORD; echo
ssh ${JUMP:+-J "$JUMP"} "$TARGET" 'sudo -S -p "" tar -C /var/lib/cloudflare-warp --exclude=./lost+found -c .' <<<"$SUDO_PASSWORD" \
  | tar -x -C "$FILES/var/lib/cloudflare-warp"
```

Copying the registration preserves the machine's mesh identity and IP. The VM tests confirmed
that these files are copied unchanged to the new `mesh` partition. Those VMs weren't on the
mesh, so they couldn't test reconnection. Reusing the same device and IP was verified
separately on 2026-11-10, with the same files copied by a different method.

Using only the token from preparation step 3 creates a new device with a new mesh IP and
leaves the old registration in the account. Once the account reaches its registration limit,
no new devices can enroll (see
[the enrollment errors below](#the-message-has-no-mesh-ip)).

If you want a new registration, delete the old one before erasing the disks. Run
`warp-cli --accept-tos registration delete` while the installed system is still running.
After the disks are erased, its registration key is gone and you can only remove the old
registration through the Zero Trust dashboard.

Then complete preparation step 4 to set the passphrase and run the same install command.

With the host key put back, the running system answers with the same key as before, and the
initrd answers with `initrd-host-key-$HOST` from sops, as before. Only a key that's new (a host
key made afresh, or a new initrd key) makes SSH refuse to connect while your workstation has
the old one saved. Remove those before unlocking:

```bash
ssh-keygen -R "$HOST-initrd"
ssh-keygen -R <the mesh IP>
ssh-keygen -R "${TARGET#*@}"
```

### Changing the disks

`nixos-rebuild` mounts existing storage. It never creates or changes partitions, the pool,
or datasets; those are created during installation. When you edit `disko.devices`:

- A size, pool option, or encryption change produces the same system build, so
  `nixos-rebuild` has nothing to apply. The installed disk layout and settings stay unchanged.
- A new mount, such as another dataset, must already exist on the machine before
  `nixos-rebuild switch` will proceed. Otherwise, it reports "You are trying to mount a
  filesystem that doesn't exist". This check in
  [lib/filesystem/mounts.nix](lib/filesystem/mounts.nix) prevents the switch from putting the
  machine into emergency mode, where you would lose SSH and mesh access.

Reinstall to apply the full disk config. If all you need is a new dataset, you can create it
by hand before switching, using the options in `disko.devices`:

```bash
sudo zfs create -o mountpoint=legacy rpool/<name>
```

Do not run `disko --mode format` for this on an installed machine. It changes every existing
partition's ID, leaving the firmware unable to find the boot loader.

### If something goes wrong

#### The install stops partway

Once installation step 1 finishes, the machine stays in the installer until rebooted. Fix
the error, set `$TARGET` to `root@<the same address>`, and rerun the install command. It skips
step 1 and starts again at step 2.

#### The install hangs after starting the installer

After printing `machine will boot into nixos in 6s...`, nixos-anywhere waits for the machine
to go offline and return as the installer. If that takes less than about ten seconds, it
misses the transition and waits indefinitely, repeating `Warning: Permanently added ...`.

Wait five minutes. If you haven't seen `### Gathering machine facts ###` a second time,
press Ctrl+C and check whether the installer is reachable:

```bash
ssh ${JUMP:+-J "$JUMP"} -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no \
  "root@${TARGET#*@}" grep installer /etc/os-release
```

If the command prints a line, the installer is running. Follow
[The install stops partway](#the-install-stops-partway) to continue. If the machine doesn't
answer, it hasn't recovered from kexec. The disks are unchanged, so power cycling it will
start the old system.

#### No message, and nothing answers

Allow five minutes for the machine to start. The initrd waits up to 90 seconds for the mesh
before sending its message. If none of the machine's addresses respond after five minutes,
it hasn't come back from the reboot and someone needs to inspect it or power cycle it.

#### The message has no mesh IP

The initrd couldn't enroll or connect to the mesh. Unlock over the LAN so the installed
system can retry with the same token.

Read the connection attempts on the machine with `journalctl -u warp-connect`. A rejected
enrollment appears as `Error(400): Bad Request`. To find Cloudflare's reason, check the
daemon's log with `journalctl -u cloudflare-warp | grep 'API error'`. So far, two errors have
come up:

- `invalid warp_connector_token`: replace the incorrect token in
  `/var/lib/cloudflare-warp/connector-token`. Fix it in sops too (`warp-connector-$HOST`, with the
  `sops set` from step 3), or the next activation puts the wrong one back.
- `tunnel links limit reached`: the account has reached its registration limit. Remove an
  unused registration in the dashboard, or run `warp-cli --accept-tos registration delete`
  on the machine that holds it.

After correcting the problem, run `systemctl restart warp-connect`. Check the mesh IP with
`ip -4 addr show dev CloudflareWARP` once the connection succeeds.

### Testing changes

[tests/install.nix](tests/install.nix) runs this procedure in VMs, from another Linux system
through installation and unlocking. After changing the disk layout, remote unlock, or mesh
setup, run `nix build .#checks.x86_64-linux.install -L`.

## The old notes

The rest is from before nexus deployed itself. The install steps above replace what used to be
"first time usage" here.

This is my dotfiles repository, containing my NixOS configuration.

### rebuilding the system

To rebuild the system, use:

```shell
system rebuild
```

This will commit the current changes to the repo and then rebuild the system with `nixos-rebuild`.

### updating the lockfile

To update:

```shell
system update
```

This will commit the current changes to the repo and then update the flake's lockfile to contain the latest hashes.

### updating the inputs/updating channels

To update an input/update a channel, you'll need to open the `flake.nix` file, manually edit the input to point to the
new channel/commit/whatever, and then update the lockfile.

## development

All you need to do is commit your changes and push. Secrets never go in the config: they're in the sops files in
[secrets](secrets/README.md), encrypted.
