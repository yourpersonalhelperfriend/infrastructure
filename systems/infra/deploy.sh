# deploy <host>... | all
#
# Deploys the commit checked out in the current directory to hosts: nixos-rebuild test, a check
# over a new ssh connection, then nixos-rebuild switch. README.md says why. It refuses a commit
# that isn't on main, and skips a host that already runs the commit's system.
#
# Settings, all from the environment:
#   DEPLOY_SSH_KEY   the deploy key (default: your own ssh keys)
#   DEPLOY_PROXY     how ssh reaches a host. The default goes through Cloudflare Access with
#                    `cloudflared access ssh`, which logs in with the service token in
#                    TUNNEL_SERVICE_TOKEN_ID / _SECRET (Access lets nothing else through). Empty
#                    means plain ssh, e.g. over the mesh (the VM test uses that)
#   DEPLOY_FLAKE     the flake (default: ./systems)

flake=${DEPLOY_FLAKE:-./systems}
proxy=${DEPLOY_PROXY-cloudflared access ssh --hostname %h}

git fetch --quiet origin main
if ! git merge-base --is-ancestor HEAD FETCH_HEAD; then
  echo "::error::$(git rev-parse HEAD) isn't on main, so it won't be deployed"
  exit 1
fi

# what each host says about deploys (tr.deployTarget). a host can be deployed once it pins its ssh
# host key, and, when ssh goes through the tunnel, once it has one (tunnelId, set after the first
# infra-apply). until then deploys skip it
info=$(nix eval --json "$flake#nixosConfigurations" --apply '
  hosts: builtins.mapAttrs (_: host: {
    inherit (host.config.tr.deployTarget) enable sshName hostKey tunnelId;
  }) hosts
' | jq --argjson tunnel "$([ -n "$proxy" ] && echo true || echo false)" '
  with_entries(select(.value.enable and .value.hostKey != null and (.value.tunnelId != null or ($tunnel | not))))
')
if [ "$*" = all ]; then
  mapfile -t hosts < <(jq -r 'keys[]' <<<"$info")
else
  hosts=("$@")
fi

# ssh settings for this script and for nixos-rebuild (through NIX_SSHOPTS), kept out of ~/.ssh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
{
  echo "UserKnownHostsFile $tmp/known_hosts"
  echo "StrictHostKeyChecking yes"
  echo "BatchMode yes"
  echo "ConnectTimeout 30"
  echo "ServerAliveInterval 15"
  if [ -n "$proxy" ]; then echo "ProxyCommand $proxy"; fi
  if [ -n "${DEPLOY_SSH_KEY:-}" ]; then
    (umask 077; printf '%s\n' "$DEPLOY_SSH_KEY" > "$tmp/key")
    echo "IdentityFile $tmp/key"
    echo "IdentitiesOnly yes"
  fi
} > "$tmp/ssh_config"
export NIX_SSHOPTS="-F $tmp/ssh_config"

failed=0
for host in "${hosts[@]}"; do
  name=$(jq -r --arg h "$host" '.[$h].sshName // empty' <<<"$info")
  if [ -z "$name" ]; then
    echo "::error::$host can't be deployed yet: it needs tunnelId and hostKey (see systems/infra/README.md)"
    failed=1
    continue
  fi
  jq -r --arg h "$host" '"\(.[$h].sshName) \(.[$h].hostKey)"' <<<"$info" >> "$tmp/known_hosts"
  target=deploy@$name

  # ControlPath=none: every call is a new connection, so a check can't ride on one opened before
  # the switch. retry: right after a switch, the tunnel may still be reconnecting
  remote() { ssh -F "$tmp/ssh_config" -o ControlPath=none "$target" "$@"; }
  retry() { for _ in 1 2 3 4 5 6; do remote "$@" && return 0; sleep 10; done; return 1; }
  failed_units() { remote systemctl list-units --state=failed --plain --no-legend | cut -d' ' -f1 | sort; }
  rebuild() { nixos-rebuild "$1" --flake "$flake#$host" --target-host "$target" --build-host "$target" --sudo; }

  echo "== $host"
  want=$(nix eval --raw "$flake#nixosConfigurations.$host.config.system.build.toplevel.outPath")
  if ! have=$(retry readlink /run/current-system); then
    echo "::error::$host: can't reach $target over ssh"
    failed=1
    continue
  fi
  if [ "$have" = "$want" ]; then
    echo "$host already runs $want"
    continue
  fi
  before=$(failed_units || true)

  echo "== $host: test (activate $want, boot default unchanged)"
  rebuild test || echo "::warning::$host: nixos-rebuild test failed, checking what the host runs now"

  if ! retry true; then
    echo "::error::$host: ssh doesn't answer after activating $want. Its boot default is still the old system, so a reboot restores it"
    failed=1
    continue
  fi
  # the activation runs in its own unit on the host and outlives a dropped connection: let it finish
  for _ in $(seq 60); do
    state=$(remote systemctl show -P ActiveState nixos-rebuild-switch-to-configuration.service || true)
    case "$state" in activating | active | deactivating | reloading) sleep 5 ;; *) break ;; esac
  done
  if now=$(remote readlink /run/current-system) && after=$(failed_units); then
    new=$(comm -13 <(echo "$before") <(echo "$after") | tr '\n' ' ')
  else
    now=unknown
  fi

  if [ "$now" = "$want" ] && [ -z "${new// /}" ]; then
    echo "== $host: switch (make $want the boot default)"
    if ! rebuild switch; then
      echo "::error::$host: nixos-rebuild switch failed"
      failed=1
    fi
    continue
  fi

  if [ "$now" = unknown ]; then
    echo "::error::$host: couldn't read what the host runs after the test"
  elif [ "$now" != "$want" ]; then
    echo "::error::$host: runs $now after the test, not $want"
  else
    echo "::error::$host: units failing since the test: $new"
  fi
  if [ "$now" != "$have" ]; then
    echo "== $host: switching back to the old system"
    remote sudo /nix/var/nix/profiles/system/bin/switch-to-configuration switch \
      || echo "::error::$host: switching back failed too. A reboot boots the old system"
  fi
  failed=1
done

exit "$failed"
