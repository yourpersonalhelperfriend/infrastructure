# the target host of the deploy-target test. `base` is what it always runs, and `system <version>`
# is a whole system for it that the test's ci deploys. the test's nix and the ci's flake both
# evaluate `system` from this file, so they get the same store paths, and the target already has
# every version in its store: nothing gets built inside the vms
{ nixpkgs, sops-nix }:
rec {

  base =
    { pkgs, ... }:
    {
      imports = [
        ../../lib/programs/essential/deploy-target
        ../../lib/meta/infra.nix
        "${sops-nix}/modules/sops"
      ];
      # this test has no secrets
      tr.secrets = "/var/empty";
      networking.hostName = "target";
      # ci reaches it by this name with plain ssh, not through a tunnel
      tr.deployTarget.sshName = "target";
      services.openssh.enable = true;
      tr.deployTarget = {
        enable = true;
        authorizedKeys = [ (import "${nixpkgs}/nixos/tests/ssh-keys.nix" pkgs).snakeOilEd25519PublicKey ];
      };
      nix.settings.experimental-features = [ "nix-command" "flakes" ];
      nix.settings.substituters = pkgs.lib.mkForce [ ];
      documentation.enable = false;
    };

  versions = {
    good.environment.etc.version.text = "good";
    # the next good version. unlike the first one, it changes nothing about the network, so its
    # `nixos-rebuild test` keeps its connection and exits cleanly
    next.environment.etc.version.text = "next";
    # a unit that fails once it's activated, while ssh keeps working
    failing =
      { pkgs, ... }:
      {
        environment.etc.version.text = "failing";
        systemd.services.broken = {
          wantedBy = [ "multi-user.target" ];
          serviceConfig.Type = "oneshot";
          serviceConfig.ExecStart = "${pkgs.coreutils}/bin/false";
        };
      };
    # no sshd: the deploy loses the host
    nossh =
      { lib, ... }:
      {
        environment.etc.version.text = "nossh";
        services.openssh.enable = lib.mkForce false;
      };
  };

  system =
    version:
    import "${nixpkgs}/nixos/lib/eval-config.nix" {
      system = "x86_64-linux";
      modules = [
        base
        versions.${version}
        # what the test driver gives the node: the vm, its backdoor and its address
        (
          { modulesPath, ... }:
          {
            imports = [
              "${modulesPath}/virtualisation/qemu-vm.nix"
              "${modulesPath}/virtualisation/guest-networking-options.nix"
              "${modulesPath}/testing/test-instrumentation.nix"
            ];
            system.switch.enable = true;
            boot.loader.grub.enable = false;
            networking.useDHCP = false;
            networking.interfaces.eth1.ipv4.addresses = [ { address = "192.168.1.2"; prefixLength = 24; } ];
            networking.extraHosts = "192.168.1.1 ci";
          }
        )
      ];
    };

}
