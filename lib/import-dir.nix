# Recursively import all .nix files under a directory.
# There are no special filenames: every .nix file is a module/fragment.
# Entrypoints that must not be auto-imported live outside scanned module dirs.
{ lib, dir }:

let
  getDir = dir: lib.mapAttrs
    (file: type:
      if type == "directory" then getDir "${dir}/${file}" else type
    )
    (builtins.readDir dir);

  files = dir: lib.collect lib.isString
    (lib.mapAttrsRecursive (path: type: lib.concatStringsSep "/" path) (getDir dir));
in
map (file: dir + "/${file}")
  (lib.filter (file: lib.hasSuffix ".nix" file) (files dir))
