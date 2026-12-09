/**
  The vm-based end-to-end tests for the trickier machinery in this repo, which the flake
  exposes as its checks. Run one with:

    nix build .#checks.x86_64-linux.<name> -L
*/
{ inputs, self }:
let
  inherit (inputs) nixpkgs;
  inherit (nixpkgs.legacyPackages.x86_64-linux.testers) runNixOSTest;
in
{

  # installs gideon over a running linux with nixos-anywhere, as README.md says (Installing a machine), then boots,
  # unlocks and logs into the result: everything but cloudflare
  install = runNixOSTest (import ./install.nix { inherit nixpkgs self; });

  # every secret a host uses is required: gideon can't evaluate without any of its keys in
  # hosts.sops.yaml (eval only, no vm)
  secrets-required = import ./secrets-required.nix { inherit nixpkgs self; };

  # the deploy script against a host with lib/programs/essential/deploy-target: test, check, switch
  deploy-target = runNixOSTest (import ./deploy-target { inherit nixpkgs self; });


}
