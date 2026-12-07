# nixpkgs' Rust hook exports AWS_LC_SYS_USE_SYSTEM=1. Gaze >= 0.6.1 pulls
# aws-lc-sys through ureq/rustls, so the build needs the nixpkgs aws-lc in
# its pkg-config path or it aborts instead of vendoring AWS-LC. Upstream's
# derivation only passes openssl.
{ lib, flake, nixpkgs }:
flake // {
  packages = lib.mapAttrs (system: packages: packages // {
    gaze = packages.gaze.overrideAttrs (old: {
      buildInputs = (old.buildInputs or [ ]) ++ [ nixpkgs.legacyPackages.${system}.aws-lc ];
    });
  }) flake.packages;
}
