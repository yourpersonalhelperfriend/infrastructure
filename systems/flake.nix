# This flake is the entrypoint of my systems.
# `inputs` contains the inputs (e.g., channels) and `outputs` contains the system definitions.
# See README.md for more.
{
  description = "KoalbyMQP/infrastructure";

  inputs = {

    # package repositories
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    nur = {
      url = "github:nix-community/NUR";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # home-manager
    home-manager = {
      # channel to source home-manager from
      url = "github:nix-community/home-manager";
      # forces home-manager to use the same hash in the lockfile as nixpkgs, which prevents desync between system and home packages
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # custom packages
    system-scripts.url = "github:tom-ricci/system-scripts/nomsg";
    nixos-hardware.url = "github:NixOS/nixos-hardware/master";
    nix-monitored.url = "github:/ners/nix-monitored";
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    terranix = {
      url = "github:terranix/terranix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

  };

  outputs =
    inputs@{
      self,
      nixpkgs,
      nur,
      home-manager,
      ...
    }:
    let

      # this dir is where we keep the sops files containing secrets
      secrets = ./secrets;

      # the sysinfo attrset contains the system architecture and inputs. it is consumed by system definitions
      sysinfo = {

        # systems must be x86. there are many parts of the configuration that assume x86 and might not work on arm
        system = "x86_64-linux";

        # specialArgs contains the inputs
        specialArgs = {

          # we bring in our flake inputs as module arguments
          inherit inputs;

          # we override lib with our own custom lib so we can have custom functions
          lib = import ./lib/meta/lib.nix { inherit inputs; };

        };

      };

      # shared modules are included here. they are consumed by system definitions
      sysmodules = [

        # system meta module
        ./lib/meta/nixos.nix

        # add the Nix User Repository
        nur.modules.nixos.default

        # sops-nix, for secrets/*.sops.yaml (its settings are in lib/meta/infra.nix)
        inputs.sops-nix.nixosModules.sops
        { tr.secrets = secrets; }

        # include home-manager as a module (necessary to rebuild the system with nixos-rebuild)
        home-manager.nixosModules.home-manager

        # home-manager also requires some extra configuration that i've decided is best to keep in the flake
        {
          # useGlobalPkgs causes home-manager to inherit nixpkgs directly. by default, even when home-manager follows
          # nixpkgs, it still uses its own internal store instead of the nix store. useGlobalPackages makes it use the
          # nix store
          # also, useGlobalPkgs allows home-manager to follow nixpkgs settings like allowUnfree instead of using its own
          home-manager.useGlobalPkgs = true;

          # this forces home-manager to install packages to /etc/profiles instead of ~/.nix-profile
          home-manager.useUserPackages = true;

          # home-manager meta module
          home-manager.sharedModules = [
            ./lib/meta/home-manager.nix
          ];

          # specialArgs needs to be explicitly passed to home-manager
          # also, our custom lib is NOT provided to home-manager because it fucks shit up, so we need to remove it
          home-manager.extraSpecialArgs = builtins.removeAttrs sysinfo.specialArgs [ "lib" ];
        }

      ];

    in
    {

      # provides infra-plan, infra-apply, and redeploy programs
      packages.x86_64-linux = import ./infra {
        inherit inputs secrets;
        hosts = self.nixosConfigurations;
      };

      # vm tests (see tests/). run one with: nix build .#checks.x86_64-linux.<name> -L
      checks.x86_64-linux = import ./tests { inherit inputs self; };

      # nixosConfigurations.<hostname> builds a system for that hostname
      # each system is defined by combining the sysinfo attrset, the shared modules, and the system module
      nixosConfigurations = {

        gideon = nixpkgs.lib.nixosSystem (
          sysinfo
          // {
            modules = sysmodules ++ [
              ./impl/gideon
            ];
          }
        );

      };

    };
}
