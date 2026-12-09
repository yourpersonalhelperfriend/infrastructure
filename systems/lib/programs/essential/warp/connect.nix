# The "wait for the daemon, enroll if needed, connect" script. The running system
# (./default.nix) and the initrd (./initrd.nix) both run it, with their own warp-cli.
#
# It has to work in the initrd, which has no grep: warp-cli's json output is matched with bash
# patterns.
{
  pkgs,
  # path to a warp-cli
  warpCli,
  # where warp keeps its state, and where the host's Mesh node token is expected
  stateDir,
}:
pkgs.writeShellScript "warp-connect" ''
  warp() { ${warpCli} --accept-tos "$@"; }

  # the daemon's ipc socket comes up a moment after the process starts
  for _ in {1..60}; do
    [[ -n "$(warp -j status 2>/dev/null)" ]] && break
    sleep 1
  done

  # enroll only when the state holds no registration at all, the same rule cloudflare's own
  # mesh container follows. (warp-cli reports {"code": "MissingRegistration", ...} then)
  if [[ "$(warp -j registration show 2>&1)" == *MissingRegistration* ]]; then
    if [[ ! -s ${stateDir}/connector-token ]]; then
      echo "no registration, and no token to enroll with (${stateDir}/connector-token): this host will NOT be on the mesh" >&2
      exit 0
    fi
    # a failed enrollment (say, the uplink isn't there yet) fails the unit, which retries
    warp connector new "$(< ${stateDir}/connector-token)" || exit 1
  fi

  # connect is persistent ("always on"): the daemon keeps retrying from here on, through any
  # outage
  warp connect
''
