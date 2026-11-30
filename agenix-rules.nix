# agenix rules: recipients allowed to decrypt each .age in this repo (discovered
# by the agenix CLI; secrets.nix is deprecated). Every secret uses the same SSH
# key. Host password secrets follow secrets/<host>-root-password.age and
# secrets/<host>-<user>-password.age, so adding a host only needs its .age files.
# Any other secret still needs age.secrets."NAME" in its consuming module.
let
  # Agenix SSH key (~/.ssh/id_ed25519_agenix). One key decrypts every secret,
  # including all per-host password hashes.
  age = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL+4H8IhyFunXFKt5W+PxJFNXm8Ngy0hS8f4elBYroeS";

  entries = builtins.readDir ./secrets;
  ageFiles = builtins.filter (
    name: entries.${name} == "regular" && builtins.match ".*\\.age" name != null
  ) (builtins.attrNames entries);
in
builtins.listToAttrs (map (name: {
  name = "secrets/${name}";
  value = { publicKeys = [ age ]; };
}) ageFiles)
