#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  install-host.sh --host <host> [options]

Required:
  --host <name>           NixOS configuration name (directory under hosts/)

Options:
  --disk <path>           Target disk (use /dev/disk/by-id/...).
                          If omitted, available disks are listed and you are prompted.
  --flake <path>          Local path to this nixdots checkout.
                          If omitted, uses NIXDOTS_FLAKE or prompts.
  --luks <file>           File containing the LUKS passphrase.
                          If omitted and the host uses LUKS, you will be prompted
                          to type the passphrase twice.
  --ssh-key <path>        Path to the agenix SSH private key.
                          If omitted, you will be prompted for the path.
  --yes                   Skip the destructive confirmation prompt
  --vm                    Install <host> as a QEMU/KVM guest: adds virtio
                          drivers and a generic kernel in a throwaway copy of
                          the checkout (original untouched). Keeps the host's
                          Secure Boot/LUKS/TPM2 settings so you can test them
                          in a VM (UEFI/OVMF; swtpm needed for TPM2).
  -h, --help              Show help

The script is destructive: it partitions/formats the target disk with disko.
EOF
}

die() { echo "ERROR: $*" >&2; exit 1; }
info() { echo "==> $*" >&2; }
need() { command -v "$1" >/dev/null 2>&1 || die "missing required command: $1"; }

nix_eval() {
  nix --extra-experimental-features 'nix-command flakes' eval "$@"
}

ask() {
  local prompt="$1" value=""
  if [[ -t 0 ]]; then
    read -r -p "$prompt" value
  else
    read -r -p "$prompt" value </dev/tty
  fi
  printf '%s' "$value"
}

ask_secret_twice() {
  local label="$1" p1="" p2=""
  if [[ -t 0 ]]; then
    IFS= read -r -s -p "$label: " p1
    echo >&2
    IFS= read -r -s -p "Confirm $label: " p2
    echo >&2
  else
    IFS= read -r -s -p "$label: " p1 </dev/tty
    echo >&2
    IFS= read -r -s -p "Confirm $label: " p2 </dev/tty
    echo >&2
  fi
  [[ -n "$p1" ]] || die "$label cannot be empty"
  [[ "$p1" == "$p2" ]] || die "$label values do not match"
  printf '%s' "$p1"
}

HOST=""
DISK=""
FLAKE=""
LUKS_FILE=""
SSH_KEY=""
CONFIRM=0
VM=0
TMP_LUKS_KEY=""
VM_TMP=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) HOST=${2:?}; shift 2 ;;
    --disk) DISK=${2:?}; shift 2 ;;
    --flake) FLAKE=${2:?}; shift 2 ;;
    --luks) LUKS_FILE=${2:?}; shift 2 ;;
    --ssh-key) SSH_KEY=${2:?}; shift 2 ;;
    --yes) CONFIRM=1; shift ;;
    --vm) VM=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

[[ -n "$HOST" ]] || { usage; die "--host is required"; }

for cmd in nix nixos-install disko sbctl awk grep install cp lsblk; do
  need "$cmd"
done

[[ $EUID -eq 0 ]] || die "run as root"

cleanup() {
  if [[ -n "$TMP_LUKS_KEY" && -f "$TMP_LUKS_KEY" ]]; then
    rm -f -- "$TMP_LUKS_KEY"
  fi
  if [[ -n "$VM_TMP" && -d "$VM_TMP" ]]; then
    rm -rf -- "$VM_TMP"
  fi
}
trap cleanup EXIT

FLAKE="${FLAKE:-${NIXDOTS_FLAKE:-}}"
if [[ -z "$FLAKE" ]]; then
  FLAKE=$(ask "Path to nixdots checkout: ")
fi
[[ -n "$FLAKE" ]] || die "path to nixdots checkout is required"
[[ -d "$FLAKE" ]] || die "flake path not found: $FLAKE"
[[ -f "$FLAKE/flake.nix" ]] || die "not a flake directory (missing flake.nix): $FLAKE"
[[ -d "$FLAKE/hosts/$HOST" ]] || die "host not found: $FLAKE/hosts/$HOST"
[[ -f "$FLAKE/hosts/$HOST/disko.nix" ]] || die "missing $FLAKE/hosts/$HOST/disko.nix"

# --vm installs a throwaway, VM-tuned copy of the checkout. The copy (not the
# original repo) becomes ~/nixdots in the target, so rebuilds inside the guest
# keep virtio support (and the host's Secure Boot/LUKS/TPM2 settings).
if [[ "$VM" == "1" ]]; then
  need tar
  info "--vm: preparing a VM-tuned copy (original checkout stays untouched)"

  ORIG_FLAKE="$FLAKE"
  VM_TMP=$(mktemp -d "${TMPDIR:-/tmp}/nixdots-vm.XXXXXX")
  FLAKE="$VM_TMP"

  # A flake inside a git repo only sees tracked files, so drop .git in the
  # copy, otherwise vm.nix (new/untracked) would be invisible to nix build.
  tar -C "$ORIG_FLAKE" -cf - \
    --exclude=.git \
    --exclude=result \
    --exclude='result-*' \
    --exclude='*.qcow2' \
    --exclude=wiki-out \
    . | tar -C "$FLAKE" -xf -
  chmod -R u+w "$FLAKE"

  cat > "$FLAKE/hosts/$HOST/vm.nix" <<'NIX'
# Install-time overrides for a QEMU/KVM guest. Never written to the repo.
{ lib, modulesPath, ... }:
{
  # virtio_blk/virtio_pci/... in stage 1: without these /dev/vda is invisible
  # and the installed system drops to emergency mode.
  imports = [ (modulesPath + "/profiles/qemu-guest.nix") ];

  systemSettings = {
    # Generic kernel: the host's cachyos x86_64-v3 build needs AVX2 and may
    # SIGILL on qemu64. Use host-passthrough/max CPU, or keep this generic.
    boot.kernelPackages = lib.mkForce null;
  };

  # Drop the host's Intel/Lenovo initrd bits (xe, kvm-intel, thermald).
  hardware.pc = {
    cpuVendor = lib.mkForce "other";
    gpuVendor = lib.mkForce "other";
  };
  hardware.cpu.intel.npu.enable = lib.mkForce false;
  boot.kernelModules = lib.mkForce [ ];

  # Guest integration (shutdown/reboot from virt-manager, etc.).
  services.qemuGuest.enable = true;
}
NIX

  # hosts/<host>/configuration.nix imports ./hardware.nix, keep that working.
  mv "$FLAKE/hosts/$HOST/hardware.nix" "$FLAKE/hosts/$HOST/hardware.orig.nix"
  printf '{ ... }: { imports = [ ./hardware.orig.nix ./vm.nix ]; }\n' \
    > "$FLAKE/hosts/$HOST/hardware.nix"
fi

# Ensure disko can find <nixpkgs> via NIX_PATH, even inside the installer ISO
# where the nix search path is not configured by default.
NIX_PATH="nixpkgs=$(nix_eval --raw --impure --expr "(builtins.getFlake \"${FLAKE}\").inputs.nixpkgs.outPath")"
export NIX_PATH

if [[ -z "$DISK" ]]; then
  info "Available disks:"
  lsblk -dpno NAME,SIZE,MODEL,TYPE | awk '$4=="disk" { $4=""; sub(/[[:space:]]+$/, ""); print "  " $0 }' >&2
  echo "  (prefer /dev/disk/by-id/... paths)" >&2
  DISK=$(ask "Target disk: ")
fi
[[ -n "$DISK" ]] || die "target disk is required"
[[ -e "$DISK" ]] || die "disk not found: $DISK"
[[ -b "$DISK" ]] || die "disk is not a block device: $DISK"

if [[ -z "$SSH_KEY" ]]; then
  SSH_KEY=$(ask "Path to agenix SSH private key: ")
fi
[[ -n "$SSH_KEY" ]] || die "SSH key path is required"
[[ -r "$SSH_KEY" ]] || die "SSH key not readable: $SSH_KEY"

info "Evaluating host settings for $HOST"
LUKS=$(nix_eval --json "${FLAKE}#nixosConfigurations.${HOST}.config.systemSettings.disko.luks.enable")
TPM2=$(nix_eval --json "${FLAKE}#nixosConfigurations.${HOST}.config.systemSettings.disko.luks.tpm2")
SECUREBOOT=$(nix_eval --json "${FLAKE}#nixosConfigurations.${HOST}.config.systemSettings.boot.secureboot.enable")
MEASURED_BOOT=$(nix_eval --json "${FLAKE}#nixosConfigurations.${HOST}.config.systemSettings.boot.secureboot.measuredBoot.enable")
USERNAME=$(nix_eval --raw "${FLAKE}#nixosConfigurations.${HOST}.config.systemSettings.users.name")
IDENTITY=$(nix_eval --raw "${FLAKE}#nixosConfigurations.${HOST}.config.systemSettings.agenix.identityPath")
if [[ "$SECUREBOOT" == "true" ]]; then
  PKI_BUNDLE=$(nix_eval --raw "${FLAKE}#nixosConfigurations.${HOST}.config.boot.lanzaboote.pkiBundle")
else
  # boot.lanzaboote.pkiBundle is undefined when Lanzaboote is disabled, and
  # `nix eval --raw` fails on null.
  PKI_BUNDLE="(not used)"
fi

[[ "$LUKS" == "true" || "$LUKS" == "false" ]] || die "could not evaluate LUKS setting"
[[ "$TPM2" == "true" || "$TPM2" == "false" ]] || die "could not evaluate TPM2 setting"
[[ "$SECUREBOOT" == "true" || "$SECUREBOOT" == "false" ]] || die "could not evaluate secureboot setting"
[[ "$MEASURED_BOOT" == "true" || "$MEASURED_BOOT" == "false" ]] || die "could not evaluate measured boot setting"
[[ -n "$USERNAME" ]] || die "could not evaluate systemSettings.users.name"

if [[ "$TPM2" == "true" && "$LUKS" != "true" ]]; then
  die "host has TPM2 enabled but LUKS disabled"
fi
if [[ "$MEASURED_BOOT" == "true" && "$SECUREBOOT" != "true" ]]; then
  die "host has measured boot enabled but Secure Boot disabled"
fi
if [[ "$MEASURED_BOOT" == "true" && "$TPM2" != "true" ]]; then
  die "host has measured boot enabled but TPM2/LUKS auto-unlock disabled"
fi

# Safety checks
# Evaluate the real value: formatting/modules vary and regex dots are wildcards.
needed=$(nix_eval --json --impure --expr \
  "(builtins.getFlake \"${FLAKE}\").nixosConfigurations.\"${HOST}\".config.fileSystems.\"/home\".neededForBoot" \
  2>/dev/null || true)
if [[ "$needed" != "true" ]]; then
  die "nixosConfigurations.${HOST} evaluates fileSystems.\"/home\".neededForBoot to '${needed:-<eval failed>}' (expected true); agenix needs /home in the initrd"
fi

if [[ "$LUKS" == "true" ]]; then
  if [[ -n "$LUKS_FILE" ]]; then
    [[ -r "$LUKS_FILE" ]] || die "LUKS password file not readable: $LUKS_FILE"
  else
    info "LUKS is enabled for $HOST. Enter the LUKS passphrase."
    PASS=$(ask_secret_twice "LUKS passphrase")
    TMP_LUKS_KEY=$(mktemp "${TMPDIR:-/tmp}/luks-pass.XXXXXX")
    chmod 0600 "$TMP_LUKS_KEY"
    printf '%s' "$PASS" > "$TMP_LUKS_KEY"
    unset PASS
    LUKS_FILE="$TMP_LUKS_KEY"
  fi
else
  info "LUKS is disabled for $HOST; skipping LUKS passphrase."
fi

if [[ "$SECUREBOOT" == "true" ]]; then
  if [[ -d /var/lib/sbctl/keys && -n "$(ls -A /var/lib/sbctl/keys 2>/dev/null || true)" ]]; then
    die "existing /var/lib/sbctl/keys found; refusing to overwrite. Clear /var/lib/sbctl/keys first if you really want new Secure Boot keys."
  fi
  if [[ ! -d /sys/firmware/efi/efivars ]]; then
    die "EFI variables not available; boot the installer in UEFI mode"
  fi
fi

if [[ "$CONFIRM" != "1" ]]; then
  echo "About to DESTROY and install host '$HOST' to '$DISK'." >&2
  echo "  flake:      $FLAKE" >&2
  if [[ "$VM" == "1" ]]; then
    echo "  vm:         true (patched copy of $ORIG_FLAKE)" >&2
  fi
  echo "  luks:       $LUKS" >&2
  echo "  tpm2:       $TPM2" >&2
  echo "  secureboot: $SECUREBOOT" >&2
  echo "  measured:   $MEASURED_BOOT" >&2
  echo "  ssh key:    $SSH_KEY" >&2
  echo "  identity:   $IDENTITY" >&2
  echo "  pki bundle: $PKI_BUNDLE" >&2
  echo >&2
  answer=$(ask "Type the host name '$HOST' to continue: ")
  [[ "$answer" == "$HOST" ]] || die "aborted"
fi

RAM_GB=$(awk '/MemTotal/ {val=$2/1024/1024; print (val == int(val)) ? int(val) : int(val)+1}' /proc/meminfo)
M=/mnt

if [[ "$SECUREBOOT" == "true" ]]; then
  info "Creating and enrolling Secure Boot keys (Setup Mode required)"
  sbctl create-keys
  sbctl enroll-keys --microsoft
fi

info "Partitioning/formatting with disko (DESTRUCTIVE)"
DISKO_ARGS=(
  --mode disko
  --argstr device "$DISK"
  --argstr ramGb "$RAM_GB"
  --argstr luks "$LUKS"
  --argstr tpm2 "$TPM2"
  --argstr measuredBoot "$MEASURED_BOOT"
)
if [[ "$LUKS" == "true" ]]; then
  DISKO_ARGS+=(--argstr passwordFile "$LUKS_FILE")
fi
disko "${DISKO_ARGS[@]}" "$FLAKE/hosts/${HOST}/disko.nix"

info "Staging agenix identity in target"
install -d -m 0755 -o 1000 -g 100 "$M/home/${USERNAME}"
install -d -m 0700 -o 1000 -g 100 "$M$(dirname "$IDENTITY")"
install -m 0600 -o 1000 -g 100 "$SSH_KEY" "$M$IDENTITY"
# Also keep a copy at the conventional home path for manual recovery/tools.
if [[ "$M$IDENTITY" != "$M/home/${USERNAME}/.ssh/id_ed25519_agenix" ]]; then
  install -d -m 0700 -o 1000 -g 100 "$M/home/${USERNAME}/.ssh"
  install -m 0600 -o 1000 -g 100 "$SSH_KEY" "$M/home/${USERNAME}/.ssh/id_ed25519_agenix"
fi

info "Copying repository to target"
install -d -m 0755 -o 1000 -g 100 "$M/home/${USERNAME}/nixdots"
cp -a "$FLAKE"/. "$M/home/${USERNAME}/nixdots/"
chown -R 1000:100 "$M/home/${USERNAME}/nixdots"

if [[ "$SECUREBOOT" == "true" ]]; then
  info "Copying Secure Boot keys to target"
  install -d -m 0755 "$M$PKI_BUNDLE" "$M/persistent/var/lib/sbctl" "$M/var/lib/sbctl"
  if [[ -d /var/lib/sbctl ]]; then
    cp -a /var/lib/sbctl/. "$M$PKI_BUNDLE/"
    cp -a /var/lib/sbctl/. "$M/persistent/var/lib/sbctl/"
    cp -a /var/lib/sbctl/. "$M/var/lib/sbctl/"
  fi
fi

info "Installing NixOS"
nixos-install --flake "$FLAKE#${HOST}" --no-root-password

info "Verifying password hashes in target /etc/shadow"
SHADOW_OK=1
for user in "$USERNAME" root; do
  hash=$(awk -F: -v u="$user" '$1==u {print $2; exit}' "$M/etc/shadow" || true)
  printf '  %s: %.3s... (%d chars)\n' "$user" "$hash" "${#hash}" >&2
  # A real hash starts with `$`; `!`/`*` prefixes (or an empty field) mean locked.
  if [[ -z "$hash" || "$hash" == "!"* || "$hash" == "*"* ]]; then
    SHADOW_OK=0
  fi
done

if [[ "$SHADOW_OK" != "1" ]]; then
  die "password hashes look locked/missing in $M/etc/shadow. Do not reboot before fixing agenix activation."
fi

info "Install completed. Next steps:"
echo "  1. Reboot." >&2
if [[ "$SECUREBOOT" == "true" ]]; then
  echo "  2. Enable Secure Boot in firmware/BIOS." >&2
fi
echo "  3. Log in with the password stored in the agenix secret." >&2
if [[ "$TPM2" == "true" ]]; then
  if [[ "$MEASURED_BOOT" == "true" ]]; then
    echo "  4. After Secure Boot is active, enroll measured boot (keep the recovery passphrase; add --tpm2-with-pin=true on attended machines): sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrlock=/var/lib/systemd/pcrlock.json /dev/disk/by-partlabel/root" >&2
  else
    echo "  4. After Secure Boot is active, enroll TPM2: sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 /dev/disk/by-partlabel/root" >&2
  fi
fi
