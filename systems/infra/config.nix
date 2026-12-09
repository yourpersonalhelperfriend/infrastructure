/**
  The OpenTofu config for deploys, written in nix with terranix. `nix run .#infra-plan` renders it
  to config.tf.json and runs tofu on it (see README.md).

  It makes what lets GitHub Actions reach the hosts: for every host with tr.deployTarget enabled, a
  Cloudflare Tunnel, a DNS name for it and an Access app in front of it. Once for all hosts, it makes
  the token and key the workflow logs in with, and the GitHub environment that holds them.

  `hosts` are all the hosts' nixos configs, `secrets` is the repo's sops
  directory, and `stateKey` is the command that hands tofu its state key.
*/
{
  lib,
  hosts,
  secrets,
  stateKey,
  ...
}:
let
  # the same on every host (lib/meta/infra.nix), so any host will do
  cf = (lib.head (lib.attrValues hosts)).config.tr.cloudflare;
  # only the hosts that turn deploys on (tr.deployTarget.enable) get a tunnel, a name and an Access app
  forHosts = f: lib.mapAttrs (name: host: f name host.config.tr.deployTarget) (
    lib.filterAttrs (_: host: host.config.tr.deployTarget.enable) hosts
  );
  secret = file: key: "\${data.sops_file.${file}.data[\"${key}\"]}";
  account_id = cf.accountId;
  repository = "infrastructure";
  environment = "\${github_repository_environment.production.environment}";
in
{

  terraform = {

    # where each provider comes from. their versions come from nixpkgs (default.nix)
    required_providers = {
      cloudflare.source = "cloudflare/cloudflare";
      github.source = "integrations/github";
      tls.source = "hashicorp/tls";
      sops.source = "carlpett/sops";
    };

    # the state lives in an R2 bucket, so it doesn't depend on any one machine. tofu reads these
    # settings before anything else, so they can't come from sops like the other secrets. the
    # bucket's access keys come from the environment instead, set by `nix run .#infra-*`.
    backend.s3 = {
      bucket = "nexus-tofu-state";
      key = "deploy/terraform.tfstate";
      region = "auto";
      endpoints.s3 = "https://${account_id}.r2.cloudflarestorage.com";
      use_lockfile = true;
      use_path_style = true;
      skip_credentials_validation = true;
      skip_region_validation = true;
      skip_requesting_account_id = true;
      skip_metadata_api_check = true;
      skip_s3_checksum = true;
    };

    # the state holds secrets (tunnel secrets, the deploy key, the service token), so tofu encrypts
    # it, and saved plans too, before they leave this machine. the key comes from sops through
    # state-key.sh.
    encryption = {
      key_provider.external.sops.command = [ stateKey "${secrets}/infra.sops.yaml" ];
      method.aes_gcm.main.keys = "key_provider.external.sops";
      state = { method = "method.aes_gcm.main"; enforced = true; };
      plan = { method = "method.aes_gcm.main"; enforced = true; };
    };

  };

  # the sops files this config reads. infra.sops.yaml holds the API tokens and other values only
  # you can read. hosts.sops.yaml holds each tunnel's secret, which the host can read as well.
  data.sops_file = {
    infra.source_file = "${secrets}/infra.sops.yaml";
    hosts.source_file = "${secrets}/hosts.sops.yaml";
  };

  # every provider gets its token here, from sops, and nothing from the environment.
  provider.cloudflare.api_token = secret "infra" "cloudflare_api_token";
  provider.github = {
    owner = "KoalbyMQP";
    token = secret "infra" "github_token";
  };

  # the zone the hosts' names go in. tofu only reads it.
  data.cloudflare_zone.main.filter.name = cf.domain;

  # the bucket the state lives in. it has to exist before tofu can run, so you make it by hand
  # once and this adopts it. prevent_destroy stops tofu from ever deleting it along with the state.
  import = [ { to = "cloudflare_r2_bucket.state"; id = "${account_id}/nexus-tofu-state/default"; } ];

  resource = {

    cloudflare_r2_bucket.state = {
      inherit account_id;
      name = "nexus-tofu-state";
      lifecycle.prevent_destroy = true;
    };

    # one tunnel per host. the host runs cloudflared with the tunnel's secret, and decides itself
    # what the tunnel reaches (only its own ssh, see deploy-target), so Cloudflare holds no config.
    cloudflare_zero_trust_tunnel_cloudflared = forHosts (
      name: _: {
        inherit account_id;
        name = "nexus-${name}";
        config_src = "local";
        tunnel_secret = secret "hosts" "tunnel-${name}";
      }
    );

    # the public name of each host's ssh, ssh.<host>.<subdomain>.<domain>, pointing at its tunnel.
    cloudflare_dns_record = forHosts (
      name: dt: {
        zone_id = "\${data.cloudflare_zone.main.zone_id}";
        name = dt.sshName;
        type = "CNAME";
        content = "\${cloudflare_zero_trust_tunnel_cloudflared.${name}.id}.cfargotunnel.com";
        proxied = true;
        ttl = 1;
      }
    );

    # what GitHub Actions shows Access to get through. it goes into the GitHub environment below.
    cloudflare_zero_trust_access_service_token.github = {
      inherit account_id;
      name = "Nexus Redeploy: GitHub Actions";
      duration = "forever";
    };

    # who Access lets through: only the workflow, with its service token. you reach the hosts over
    # the mesh as before, not through this.
    cloudflare_zero_trust_access_policy.ci = {
      inherit account_id;
      name = "Nexus Redeploy: GitHub Actions";
      decision = "non_identity";
      include = [ { service_token.token_id = "\${cloudflare_zero_trust_access_service_token.github.id}"; } ];
    };

    # Access in front of each host's ssh name, so the tunnel only carries connections that bring
    # the service token. self_hosted is the type for `cloudflared access ssh` clients.
    cloudflare_zero_trust_access_application = forHosts (
      name: dt: {
        inherit account_id;
        name = "Nexus Redeploy SSH ${name}";
        type = "self_hosted";
        domain = dt.sshName;
        session_duration = "24h";
        policies = [ { id = "\${cloudflare_zero_trust_access_policy.ci.id}"; precedence = 1; } ];
      }
    );

    # the key the workflow logs in to the hosts with, as `deploy`. tofu makes it, so no person ever
    # holds the private half. the hosts trust its public half (tr.deployTarget.authorizedKeys).
    tls_private_key.deploy.algorithm = "ED25519";

    # the GitHub environment the workflow's deploy job runs in. only main may use it, so only a
    # commit on main can get at the secrets below.
    github_repository_environment.production = {
      inherit repository;
      environment = "production";
      deployment_branch_policy = { protected_branches = false; custom_branch_policies = true; };
    };
    github_repository_environment_deployment_policy.main = {
      inherit repository environment;
      branch_pattern = "main";
    };

    # what the workflow gets from the environment: the deploy key, the Access service token, and a
    # read-only GitHub token so nix can fetch the flake's private inputs, if any.
    github_actions_environment_secret = lib.mapAttrs (secret_name: plaintext_value: {
      inherit repository environment secret_name plaintext_value;
    }) {
      DEPLOY_SSH_KEY = "\${tls_private_key.deploy.private_key_openssh}";
      CF_ACCESS_CLIENT_ID = "\${cloudflare_zero_trust_access_service_token.github.client_id}";
      CF_ACCESS_CLIENT_SECRET = "\${cloudflare_zero_trust_access_service_token.github.client_secret}";
      NIX_GITHUB_TOKEN = secret "infra" "github_read_token";
    };

  };

  # what goes back into the hosts' configs after an apply. none of it is secret.
  output = {
    deploy_public_key.value = "\${tls_private_key.deploy.public_key_openssh}";
    tunnel_ids.value = forHosts (name: _: "\${cloudflare_zero_trust_tunnel_cloudflared.${name}.id}");
  };

}
