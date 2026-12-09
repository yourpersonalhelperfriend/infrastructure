/**
  This is NOT a module. This file overrides lib with functions. It should not be imported into any module.

  Note that lib is only overrided for NixOS modules, not home-manager modules. None of the functions in this file can be
  used in home-manager modules.

  TODO: refactor to use inputs, specialArgs, or something else so it won't ever conflict with a lib function
*/
{
  inputs,
  ...
}:
inputs.nixpkgs.lib.extend (
  final: prev: {
    tr_oos =
      basename: path:
      basename
      + "/"
      + inputs.nixpkgs.lib.concatStringsSep "/" (
        inputs.nixpkgs.lib.drop 3 (
          inputs.nixpkgs.lib.splitString "/" (inputs.nixpkgs.lib.removePrefix "/" (builtins.toString path))
        )
      );
  }
)
