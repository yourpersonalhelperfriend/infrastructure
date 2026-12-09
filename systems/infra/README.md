# infra

What lets GitHub Actions deploy the hosts when main changes, and the deploy itself.

```
push to main ─► GitHub Actions, environment "production" (only main can use it)
                  nix run ./systems#deploy -- all
                  │  ssh deploy@ssh.<host>.<subdomain>.<domain>
                  │  through cloudflared and Cloudflare Access (service token)
                  ▼
                Cloudflare Tunnel ─► the host's sshd ─► nixos-rebuild test, check, switch
```

| File | What it is |
|---|---|
| `deploy.sh` | The deploy: for each host the commit changes, `nixos-rebuild test`, a check over a new ssh connection, then `nixos-rebuild switch`. If the check fails, it switches the host back. The flake builds it as `deploy`, and the workflow (`.github/workflows/deploy.yml`) and the VM test (`tests/deploy-target`) both run that |
| `config.nix` | The OpenTofu config, in nix (terranix): tunnels, DNS names and Access apps for the hosts, the deploy key and service token, the GitHub environment that holds them, the state bucket |
| `state-key.sh` | How OpenTofu gets the key it encrypts its state with. It decrypts the key from sops |
| `default.nix` | Builds `deploy`, `infra-plan` and `infra-apply` for the flake. OpenTofu and its providers come from nixpkgs, so nothing is downloaded and flake.lock pins them |

What each host needs is in its own config: `tr.deployTarget` in `impl/<host>/default.nix`, and the
module in `lib/programs/essential/deploy-target`. The domain and the Cloudflare account are in
`lib/meta/infra.nix`. The secrets are in `../secrets` (see its README).

OpenTofu only runs from your machine, never in CI.

## Why the deploy works this way

`nixos-rebuild test` activates the new system but leaves the boot default alone. So a system that
breaks ssh, the tunnel or the network is never made permanent: the deploy can't reach the host to
switch it, and a reboot boots the old system. The check uses a new ssh connection, so it proves
that a fresh login still works through the tunnel.

The host builds its own system (`--build-host`). The runner only evaluates the flake and copies
the derivations over, which is much less to send through the tunnel than a built system.

The `deploy` user can use sudo for anything, so its key is as good as root. It's safe because only
GitHub has the private half, and GitHub only hands it to jobs on main.

## Setting it up (once)

You need `sops` and an age key (or an ssh ed25519 key, which sops can use too).

0. **Rotate what used to be in git.** The old values stay in git history, so make new ones before they
   go into sops: a new remote-unlock Discord webhook, a new fine-grained GitHub token (read-only
   Contents on any private flake inputs), and a new password (`passwd` for `thomas` and `root` on every
   host you won't reinstall). For hosts you will (re)install, make their ssh host key and initrd host
   key ahead now (step 3 of "Installing a machine" in `../README.md`). Make the new values first and
   revoke the old ones only after the hosts run with the new ones (step 8): a host still has the old
   token in its `nix.conf` and the old webhook in `/boot` until then.

1. **Your age key.** `age-keygen -o ~/.config/sops/age/keys.txt`, or reuse one. Note its public
   key (`age1...`).

2. **Each host's age key**, made from its ssh host key. On the host:
   `nix run nixpkgs#ssh-to-age -- < /etc/ssh/ssh_host_ed25519_key.pub` (a host installed from
   now on gets its key made ahead, in step 3 of "Installing a machine" in `../README.md`, so you
   have it before it exists).
   Check that `tr.deployTarget.hostKey` in `impl/<host>/default.nix` matches
   `cat /etc/ssh/ssh_host_ed25519_key.pub` (without the comment).

3. **`.sops.yaml`** at the repo root. It tells sops who can read which file:

   ```yaml
   keys:
     - &thomas age1...you
     - &gideon age1...gideon
   creation_rules:
     - path_regex: systems/secrets/infra\.sops\.yaml$
       key_groups: [{ age: [*thomas] }]
     - path_regex: systems/secrets/hosts\.sops\.yaml$
       key_groups: [{ age: [*thomas, *gideon] }]
   ```

4. **The state bucket and its key.** Make the bucket once
   (`wrangler r2 bucket create nexus-tofu-state`, or in the dashboard), then an R2 API token that
   can read and write it (dashboard → R2 → Manage API tokens). OpenTofu adopts the bucket on the
   first apply.

5. **The tokens.** Make the Cloudflare and GitHub tokens listed in `../secrets/README.md`.

6. **The sops files.** From `systems/`, `sops secrets/infra.sops.yaml` and
   `sops secrets/hosts.sops.yaml`, with the keys `../secrets/README.md` lists. Then
   `git add` both (and `.sops.yaml`), because the flake only sees files git tracks. Every key a
   host uses is required. Until `hosts.sops.yaml` has them all the hosts don't evaluate (each
   missing key fails with the command that adds it), so nothing can be built or deployed.
   `tunnel-<host>` is the exception, since no host checks it before it has a tunnel, but
   step 7 fails without it.

   If a host is already installed, put in what it has instead of making new values, so that
   nothing changes for it. That means its initrd key from `/etc/secrets/initrd/ssh_host_ed25519_key`
   (then your `<host>-initrd` entry in `known_hosts` stays valid) and its Mesh node token from
   `/var/lib/cloudflare-warp/connector-token`. Both are root-only. Read them with
   `ssh <host> 'sudo -S -p "" cat <file>'` and pipe that to `jq -Rs .` for `sops set` (don't add
   `-t`, because it would put carriage returns in the value).

7. **Apply**, from `systems/` (nix needs a token for any private flake inputs,
   for example `export NIX_CONFIG="access-tokens = github.com=$(sops -d --extract '["github_read_token"]' secrets/infra.sops.yaml)"`):

   ```
   nix run .#infra-plan
   nix run .#infra-apply
   ```

   At the end it prints `deploy_public_key` and `tunnel_ids`.

8. **Back into the repo, one PR.** For each host, in `impl/<host>/default.nix`, set
   `tr.deployTarget.authorizedKeys = [ "<deploy_public_key>" ]` and
   `tr.deployTarget.tunnelId = "<its tunnel id>"`. Deploy this PR's branch by hand before you
   merge it, with `nixos-rebuild test` and then `switch` (the commands are under "Changing a
   machine" in `../README.md`). Until then the host's cloudflared isn't running, so the deploy
   that the merge starts couldn't reach it. And `switch` on its own installs the boot loader
   before it activates, so the new webhook and initrd key wouldn't reach `/boot`. After the
   merge, the workflow should log that the host already runs the commit's system. From then on,
   each merge to main deploys itself.

## Day to day

- **A new host.** Follow "Installing a machine" in `../README.md`. It makes the host's ssh host
  key and its secrets before the install, and gives it a tunnel afterwards. Until it has a
  `tunnelId`, deploys skip it. A host key kept in `infra.sops.yaml` (`host-key-<host>`) survives
  reinstalls, and so do the age key and the pin.
- **Deploy by hand.** Actions → deploy → Run workflow, one host or all. Access only lets the
  workflow through, so from your own machine you use the mesh as usual (`nixos-rebuild switch` on
  the host, or `--target-host` over the mesh).
- **A deploy that lost ssh.** Reboot the host. It boots the old system.

## Rotating secrets

- **The deploy key.** The private half is in GitHub and the public half is in the hosts' config,
  so it takes two PRs. First add `tls_private_key.deploy_next` to `config.nix` with an output for
  its public key, apply, and open a PR that adds that key to each host's `authorizedKeys` next to
  the old one. The merge deploys with the old key. Then point `DEPLOY_SSH_KEY` at `deploy_next`,
  apply, and open a PR that removes the old key.
- **The Access service token.** `nix run .#infra-apply -- -replace=cloudflare_zero_trust_access_service_token.github` (from `systems/`)
  makes a new one and updates the GitHub secrets in the same apply.
- **The state key.** OpenTofu can read the state with the old key and write it with the new one
  (`fallback` in the encryption method, see
  https://opentofu.org/docs/language/state/encryption/#key-and-method-rollover). That isn't set
  up here, since it's rare. To rotate it, add a second key provider for the old key, apply once, then remove it.
