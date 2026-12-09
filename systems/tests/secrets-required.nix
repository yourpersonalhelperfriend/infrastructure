/**
  An eval-only check that every secret a host uses is required (lib/meta/infra.nix): gideon,
  with a secrets/hosts.sops.yaml that lacks all of its keys (the same as no file at all), fails
  one assertion per key, each naming its key; with every key it fails none of them. nothing is
  built or decrypted: the check is a file made only if both hold.

  Run it with:

    nix build .#checks.x86_64-linux.secrets-required
*/
{
  nixpkgs,
  self,
}:
let
  inherit (nixpkgs) lib;

  # every key gideon needs
  keys = [
    "github-access-token"
    "user-password-hash"
    "unlock-webhook"
    "initrd-host-key-gideon"
    "warp-connector-gideon"
  ];

  # the messages of the assertions gideon fails with a hosts.sops.yaml that has these keys
  failedWith =
    present:
    let
      config =
        (self.nixosConfigurations.gideon.extendModules {
          modules = [ { tr.hostsSopsKeys = lib.mkForce present; } ];
        }).config;
    in
    map (a: a.message) (lib.filter (a: !a.assertion) config.assertions);

  without = failedWith [ ];
  complete = failedWith keys;
  mentions = messages: key: lib.any (lib.hasInfix key) messages;
in
assert lib.assertMsg (lib.all (mentions without) keys)
  "gideon evaluates without some of its keys: ${toString (lib.filter (k: !mentions without k) keys)}";
assert lib.assertMsg (
  !lib.any (mentions complete) keys
) "gideon fails a secret assertion with every key: ${toString complete}";
nixpkgs.legacyPackages.x86_64-linux.runCommand "secrets-required" { } "touch $out"
