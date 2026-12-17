{ lib, pkgs, ... }:
{
  _module.args.utils = import ./utils.nix { inherit lib; };

  # A derivation around a package which supplies fixed flags/environment to executables.
  # See pkgs/wrap-package for what it can and cannot redirect.
  _module.args.wrapPackage = import ../../pkgs/wrap-package { inherit lib pkgs; };
}
