/**
  This is NOT a module. It builds the flake's tools for deploying (see README.md):

    - `deploy`: deploys hosts from a checkout of main (deploy.sh). The GitHub workflow runs it, and
      so does the VM test, so both run the same script with the same tools.
    - `infra-plan` and `infra-apply`: render config.nix to config.tf.json and run OpenTofu on it.
*/
{
  inputs,
  secrets,
  hosts,
}:
let

  pkgs = inputs.nixpkgs.legacyPackages.x86_64-linux;
  inherit (inputs) terranix;

  # opentofu with its providers from nixpkgs, so their versions come from flake.lock and tofu never
  # downloads any
  opentofu = pkgs.opentofu.withPlugins (p: [
    p.cloudflare_cloudflare
    p.integrations_github
    p.hashicorp_tls
    p.carlpett_sops
  ]);

  # tofu runs this to get the key its state is encrypted with (see state-key.sh)
  stateKey = pkgs.writeShellApplication {
    name = "state-key";
    runtimeInputs = [ pkgs.sops pkgs.jq ];
    text = builtins.readFile ./state-key.sh;
  };

  config = terranix.lib.terranixConfiguration {
    inherit pkgs;
    modules = [ ./config.nix ];
    extraArgs = {
      inherit secrets;
      inherit hosts;
      stateKey = "${stateKey}/bin/state-key";
    };
  };

  # runs in infra/ of the checkout, where tofu keeps its working files. the R2
  # keys for the state bucket are the one thing passed through the environment, because tofu reads
  # the backend settings before it can read any data source (see config.nix)
  tofu =
    action:
    pkgs.writeShellApplication {
      name = "infra-${action}";
      runtimeInputs = [ opentofu pkgs.sops pkgs.git ];
      text = ''
        cd "$(git rev-parse --show-toplevel)/systems/infra"
        install -m644 ${config} config.tf.json
        AWS_ACCESS_KEY_ID=$(sops -d --extract '["r2_access_key_id"]' ${secrets}/infra.sops.yaml)
        AWS_SECRET_ACCESS_KEY=$(sops -d --extract '["r2_secret_access_key"]' ${secrets}/infra.sops.yaml)
        export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY
        tofu init -input=false >/dev/null
        exec tofu ${action} "$@"
      '';
    };

in
{

  deploy = pkgs.writeShellApplication {
    name = "deploy";
    runtimeInputs = [
      pkgs.nixos-rebuild-ng
      pkgs.openssh
      pkgs.cloudflared
      pkgs.git
      pkgs.jq
    ];
    text = builtins.readFile ./deploy.sh;
  };

  infra-plan = tofu "plan";
  infra-apply = tofu "apply";

}
