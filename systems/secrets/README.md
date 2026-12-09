# secrets

The repo's sops files. They're encrypted, so they're safe to commit. `.sops.yaml` at the repo root
says who can decrypt each one. The hosts find this directory through `tr.secrets` (set in
`flake.nix`).

| File | Who can read it | What's in it |
|---|---|---|
| `hosts.sops.yaml` | you and every host | the hosts' secrets, see below |
| `infra.sops.yaml` | only you | what OpenTofu runs with, see below |

`hosts.sops.yaml`. Every key a host uses is required. If a host is missing one it fails to
evaluate, with a message that says how to add it (each module asserts its keys against `tr.hostsSopsKeys`, see
`lib/meta/infra.nix`). So the file needs all of these before any host is built. Every host can
read every key in here.

| Key | Who needs it | What it is |
|---|---|---|
| `tunnel-<host>` | hosts with `tr.deployTarget` (OpenTofu needs it before the host has a `tunnelId`) | The host's tunnel secret (`openssl rand -base64 32`). The host's cloudflared uses it, and OpenTofu creates the tunnel with it |
| `github-access-token` | every host | The GitHub token nix fetches with on the hosts (`lib/meta/nixos.nix`), the bare token: fine-grained, read-only Contents on any private flake inputs (none today; it still gets nix past rate limits). Root and wheel can read it. Deploys don't use it, the workflow has its own |
| `user-password-hash` | every host | The password of your user and of root, as `mkpasswd -m sha-512` prints it (`lib/users/default.nix`). Used when the install creates the accounts: an account that exists keeps its password, so change it with `passwd` on a host you don't reinstall |
| `unlock-webhook` | hosts with `tr.remoteUnlock` | The Discord webhook URL a locked host posts its unlock message to (`lib/filesystem/remote-unlock.nix`) |
| `initrd-host-key-<host>` | hosts with `tr.remoteUnlock` | The private ssh host key the host's initrd answers with (`ssh-keygen -t ed25519`), so a reinstall keeps it (`lib/filesystem/remote-unlock.nix`) |
| `warp-connector-<host>` | hosts with `tr.warp.connector` | The host's Mesh node token from the Zero Trust dashboard (`lib/programs/essential/warp/default.nix`). Only used to enroll, when the host has no registration, but every activation copies it over `/var/lib/cloudflare-warp/connector-token`, so an installed host needs its real token here (the one in that file), not a placeholder |

The checks (`tests/`) never read this file. The install test makes its own `hosts.sops.yaml` with
throwaway keys while it builds, and the others don't use these secrets.

`infra.sops.yaml`:

| Key | What it is |
|---|---|
| `cloudflare_api_token` | Cloudflare API token. Account: Cloudflare Tunnel Edit, Access: Apps and Policies Edit, Access: Service Tokens Edit, Workers R2 Storage Edit. Zone `tr.cloudflare.domain`: DNS Edit, Zone Read |
| `github_token` | Fine-grained token for KoalbyMQP/infrastructure: Administration, Environments and Secrets, read and write. OpenTofu sets up the `production` environment with it |
| `host-key-<host>` | Optional: the private half of each host's ssh host key, which the install steps in `../README.md` make before the install. Kept here (or in your password manager) so a reinstall keeps the host's identity: its age key, `tr.deployTarget.hostKey` and everyone's `known_hosts`. OpenTofu reads the whole file, so its encrypted state holds a copy too |
| `github_read_token` | Fine-grained token, read-only (Contents) for KoalbyMQP/infrastructure (and any private flake inputs). The workflow gets it, so nix can fetch them |
| `r2_access_key_id`, `r2_secret_access_key` | An R2 API token for the `nexus-tofu-state` bucket (S3 credentials), where OpenTofu keeps its state |
| `state_key` | The key OpenTofu encrypts its state with (`openssl rand -base64 32`). Losing it loses the state |
