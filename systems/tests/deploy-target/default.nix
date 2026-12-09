/**
  VM test of deploys: the workflow's deploy script (infra/deploy.sh, the flake's `deploy`) run from
  a `ci` machine against a `target` with lib/programs/essential/deploy-target. Only Cloudflare is
  left out: ci reaches the target with plain ssh.

  ci has a clone of a repo whose flake describes the target (host.nix), plus a bare repo standing in
  for GitHub. Every version of the target's system is already in the target's store, so the real
  nixos-rebuild runs, but has nothing to build.

  Steps:
    1. a new version on main → test, check, switch: the target runs it and boots it. this one
       changes the network, so nixos-rebuild loses its connection during the test, and the check
       still has to find the activation finished
    2. the same commit again → nothing to do
    3. the next version, where nothing drops → test, check, switch
    4. a commit that isn't on main → refused, the target is untouched
    5. a version with a unit that fails → switched back, the boot default never changed
    6. a version without sshd → the deploy fails and says a reboot restores the old system, and
       the boot default is still the old system
*/
{ nixpkgs, self }:
let
  inherit (self.inputs) sops-nix;
  pkgs = nixpkgs.legacyPackages.x86_64-linux;
  keys = import "${nixpkgs}/nixos/tests/ssh-keys.nix" pkgs;
  host = import ./host.nix { inherit nixpkgs sops-nix; };
  toplevel = version: (host.system version).config.system.build.toplevel;

  lockPath = input: {
    locked = { type = "path"; path = "${input}"; inherit (input) narHash lastModified; };
    original = { type = "path"; path = "${input}"; };
  };

  # the flake in ci's repo, locked to the same nixpkgs and sops-nix as this flake
  ciFlake = pkgs.linkFarm "ci-flake" {
    "flake.nix" = pkgs.writeText "flake.nix" ''
      {
        inputs.nixpkgs.url = "path:${nixpkgs}";
        inputs.sops-nix = { url = "path:${sops-nix}"; flake = false; };
        outputs = { nixpkgs, sops-nix, ... }:
          let
            host = import ./tests/deploy-target/host.nix { inherit nixpkgs sops-nix; };
            read = file: nixpkgs.lib.trim (builtins.readFile file);
          in {
            # the host key is only known once the vm runs. deploys don't change the system for it
            nixosConfigurations.target = (host.system (read ./version)).extendModules {
              modules = [ { tr.deployTarget.hostKey = read ./hostkey; } ];
            };
          };
      }
    '';
    "flake.lock" = pkgs.writeText "flake.lock" (
      builtins.toJSON {
        version = 7;
        root = "root";
        nodes = {
          root.inputs = { nixpkgs = "nixpkgs"; sops-nix = "sops-nix"; };
          nixpkgs = lockPath nixpkgs;
          sops-nix = lockPath sops-nix // { flake = false; };
        };
      }
    );
  };
in
{
  name = "deploy-target";

  nodes.target = {
    imports = [ host.base ];
    virtualisation.additionalPaths = map toplevel (builtins.attrNames host.versions);
    virtualisation.memorySize = 1536;
  };

  nodes.ci =
    { lib, ... }:
    {
      environment.systemPackages = [ self.packages.x86_64-linux.deploy pkgs.git ];
      nix.settings = {
        experimental-features = [ "nix-command" "flakes" ];
        substituters = lib.mkForce [ ];
        flake-registry = "";
      };
      virtualisation.additionalPaths = [ ciFlake self ];
      virtualisation.memorySize = 2560;
      virtualisation.cores = 2;
    };

  testScript = ''
    from datetime import timedelta

    def system(path):
        return target.succeed(f"readlink -f {path}").strip()

    def commit(version, branch="main"):
        ci.succeed(
            f"cd /repo && (git checkout -q {branch} 2>/dev/null || git checkout -qb {branch})"
            f" && echo {version} > systems/version && git add -A"
            f" && git -c user.name=ci -c user.email=ci@test commit -qm {version}"
            f" && git push -q origin {branch}"
        )

    def deploy():
        status, out = ci.execute(
            "cd /repo && DEPLOY_PROXY= DEPLOY_SSH_KEY=\"$(cat ${keys.snakeOilEd25519PrivateKey})\" deploy target 2>&1",
            timeout=timedelta(minutes=30),
        )
        print(out)
        return status, out

    good, second, nossh = "${toplevel "good"}", "${toplevel "next"}", "${toplevel "nossh"}"

    start_all()
    target.wait_for_unit("sshd.service")
    ci.wait_for_unit("multi-user.target")
    hostkey = target.succeed("cut -d' ' -f1,2 /etc/ssh/ssh_host_ed25519_key.pub").strip()

    ci.succeed(
        "git init -q --bare -b main /srv/origin.git && git clone -q /srv/origin.git /repo",
        "cp -r ${self} /repo/systems && chmod -R u+w /repo/systems",
        "cp ${ciFlake}/flake.nix ${ciFlake}/flake.lock /repo/systems/",
        f"echo '{hostkey}' > /repo/systems/hostkey",
    )

    with subtest("a new version on main: test, check, switch"):
        commit("good")
        status, out = deploy()
        assert status == 0, "the deploy failed"
        assert out.index("test (activate") < out.index("switch (make"), "test must come before switch"
        assert system("/run/current-system") == good
        assert system("/nix/var/nix/profiles/system") == good
        assert target.succeed("cat /etc/version") == "good"

    with subtest("the same commit again: nothing to do"):
        status, out = deploy()
        assert status == 0 and "already runs" in out

    with subtest("the next version: nixos-rebuild test exits cleanly, then the switch"):
        commit("next")
        status, out = deploy()
        assert status == 0 and "nixos-rebuild test failed" not in out, "the deploy failed"
        assert system("/run/current-system") == second
        assert system("/nix/var/nix/profiles/system") == second

    with subtest("a commit that isn't on main is refused"):
        commit("failing", branch="side")
        status, out = deploy()
        assert status != 0 and "isn't on main" in out
        assert system("/run/current-system") == second
        ci.succeed("cd /repo && git checkout -q main")

    with subtest("a failing unit: switched back, boot default unchanged"):
        commit("failing")
        status, out = deploy()
        assert status != 0 and "broken.service" in out and "switching back" in out
        assert system("/run/current-system") == second
        assert system("/nix/var/nix/profiles/system") == second
        assert target.succeed("cat /etc/version") == "next"

    with subtest("no sshd: the deploy fails, the boot default is still the old system"):
        commit("nossh")
        status, out = deploy()
        assert status != 0 and "a reboot restores it" in out
        assert system("/run/current-system") == nossh
        assert system("/nix/var/nix/profiles/system") == second
        # what a reboot would do: start the boot default
        target.succeed("/nix/var/nix/profiles/system/bin/switch-to-configuration switch")
        target.wait_for_unit("sshd.service")
        assert target.succeed("cat /etc/version") == "next"
  '';
}
