# Package overrides for flake inputs.
#
# Each file overrides one input's package set, so modules can keep using
# `inputs.<name>.packages.<system>` unchanged.
{ inputs }:
let
  inherit (inputs.nixpkgs) lib;
in
inputs // {
  gaze = import ./gaze.nix {
    inherit lib;
    flake = inputs.gaze;
    nixpkgs = inputs.nixpkgs;
  };
}
