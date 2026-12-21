#!/usr/bin/env bash
# Create a libvirt/QEMU VM that mirrors a nixdots host's firmware settings:
#   - UEFI (OVMF) vs legacy BIOS, based on the host's boot loader.
#   - Secure Boot in Setup Mode (OVMF secure code + blank NVRAM), so sbctl can
#     create/enroll keys from the guest.
#   - TPM 2.0 via swtpm when the host uses systemSettings.disko.luks.tpm2.
#
# The host configuration is only evaluated, never modified.
set -euo pipefail

STAGE_DIR=""
SHARE_STAGE=""
cleanup() {
  if [[ -n "$STAGE_DIR" && -d "$STAGE_DIR" ]]; then
    rm -rf "$STAGE_DIR"
  fi
}
trap cleanup EXIT

usage() {
  cat <<'EOF'
Usage:
  create-vm.sh --host <host> [options]

Required:
  --host <name>           NixOS configuration name (directory under hosts/)
  --iso <path>            NixOS installer ISO

Options:
  --flake <path>          Local path to this nixdots checkout.
                          Default: NIXDOTS_FLAKE, the git root of the cwd, or cwd.
  --name <name>           libvirt domain name (default: <host>-vm).
  --disk-size <GiB>       Size for a new qcow2 image (default: 40). The image is
                          always created at
                          /var/lib/libvirt/images/<name>.qcow2. An existing
                          image is reused, not recreated.
  --ram <MiB>             Guest memory (default: half of host RAM, capped at
                          8192 MiB).
  --vcpus <n>             Guest vCPUs (default: half of host CPUs, capped at 4).
  --firmware <mode>       auto, uefi or bios (default: auto).
                          auto follows the selected host's boot loader.
  --share <spec>          Copy a host path into the guest. Repeatable.
                          Format: <path>[:<tag>].
                          Paths are copied into a writable virtual disk at the
                          root with the tag as their name. Edits made in the VM
                          stay in that disk, never in the host files. Files stay
                          files; directories keep their contents. Default tag:
                          basename(path). Example:
                            --share /home/rodri/nixdots:nixdots
  --share-size <MiB>      Size of the writable share disk (default: 1024).
                          Only used when the disk is first created.
  --print-xml             Print the generated persistent domain XML and exit
                          (does not define or start the VM).
  -h, --help              Show help.

Secure Boot guests are created in UEFI Setup Mode (no keys enrolled), so the
installer can run `sbctl create-keys` and `sbctl enroll-keys --microsoft`.
TPM 2.0 guests use swtpm with persistent state, so PCR 7 stays valid across
reboots and systemd-cryptenroll can seal the LUKS key to it.

The <HOST>-SHARES disk is empty by default. It contains only the paths given to
--share, directly at its root with the tag as their name. It is writable: edits
stay inside the VM's disk and do not change the host files. An existing share
disk is reused, so its edits survive a VM recreation; remove it to repopulate
it from --share. The same snapshots are also exported as read-only 9p tags.
Mount the writable disk at /dev/disk/by-label/<HOST>-SHARES.
EOF
}

die() { echo "ERROR: $*" >&2; exit 1; }
info() { echo "==> $*" >&2; }
warn() { echo "WARNING: $*" >&2; }
need() { command -v "$1" >/dev/null 2>&1 || die "missing required command: $1"; }

nix_eval() {
  nix --extra-experimental-features 'nix-command flakes' eval "$@"
}

mkfs_ext4_cmd() {
  if command -v mkfs.ext4 >/dev/null 2>&1; then
    mkfs.ext4 "$@"
  else
    nix --extra-experimental-features 'nix-command flakes' shell nixpkgs#e2fsprogs --command mkfs.ext4 "$@"
  fi
}

build_share_disk() {
  local out="$1" tag
  STAGE_DIR=$(mktemp -d)
  if (( ${#SHARE_TAGS[@]} > 0 )); then
    for tag in "${SHARE_TAGS[@]}"; do
      if [[ "${SHARE_IS_FILE[$tag]}" == "1" ]]; then
        cp -a "$SHARE_STAGE/$tag/${SHARE_BASE[$tag]}" "$STAGE_DIR/$tag"
      else
        cp -a "$SHARE_STAGE/$tag" "$STAGE_DIR/$tag"
      fi
    done
    info "Included --share copies in the writable $PEN_LABEL disk"
  else
    info "Building an empty writable $PEN_LABEL disk (no --share paths given)"
  fi

  need truncate
  rm -f "$out"
  truncate -s "${SHARE_SIZE}M" "$out"
  mkfs_ext4_cmd -q -F -L "$PEN_LABEL" -d "$STAGE_DIR" "$out"
  [[ -s "$out" ]] || die "failed to build share disk: $out"
}

stage_shares() {
  local spec source tag extra base staged
  declare -A seen=()

  for spec in "${SHARES[@]}"; do
    IFS=: read -r source tag extra <<<"$spec"
    [[ -n "$source" ]] || die "empty --share path in '$spec'"
    [[ -z "$extra" ]] || die "--share accepts only <path>[:<tag>]; copies are always read-only"
    [[ -e "$source" ]] || die "--share path not found: $source"
    source=$(realpath "$source")
    base=${source##*/}
    tag=${tag:-$base}

    [[ "$tag" =~ ^[A-Za-z0-9._-]+$ ]] || die "invalid --share tag '$tag' in '$spec'"
    [[ "$tag" != "." && "$tag" != ".." ]] || die "invalid --share tag '$tag' in '$spec'"
    [[ -z "${seen[$tag]:-}" ]] || die "duplicate --share tag '$tag'"
    seen[$tag]=1
    SHARE_TAGS+=("$tag")
    SHARE_IS_FILE[$tag]=0
    SHARE_BASE[$tag]="$base"
    [[ "$source" != *,* && "$tag" != *,* ]] || die "--share spec contains a comma: $spec"

    # Independent snapshot. The staging directory is required because 9p
    # cannot export a single file, the pen itself keeps files at its root.
    staged="$SHARE_STAGE/$tag"
    rm -rf "$staged"
    mkdir -p "$staged"
    if [[ -d "$source" ]]; then
      cp -a "$source"/. "$staged"/
    elif [[ -f "$source" ]]; then
      SHARE_IS_FILE[$tag]=1
      cp -a "$source" "$staged/$base"
    else
      die "--share path is neither a file nor a directory: $source"
    fi
    info "Copied share '$tag' from $source to $staged (read-only snapshot)"
  done
}

share_args() {
  local tag
  for tag in "${SHARE_TAGS[@]}"; do
    ARGS+=(--filesystem "type=mount,source=$SHARE_STAGE/$tag,target=$tag,readonly=on")
  done
}

HOST=""
FLAKE=""
ISO=""
NAME=""
DISK_SIZE=40
RAM=""
VCPUS=""
CONNECT="qemu:///system"
NETWORK="network=default,model=virtio"
FIRMWARE="auto"
SHARES=()
SHARE_TAGS=()
SHARE_SIZE=1024
declare -A SHARE_IS_FILE=()
declare -A SHARE_BASE=()
PRINT_XML=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) HOST=${2:?}; shift 2 ;;
    --flake) FLAKE=${2:?}; shift 2 ;;
    --iso) ISO=${2:?}; shift 2 ;;
    --name) NAME=${2:?}; shift 2 ;;
    --disk-size) DISK_SIZE=${2:?}; shift 2 ;;
    --ram) RAM=${2:?}; shift 2 ;;
    --vcpus) VCPUS=${2:?}; shift 2 ;;
    --firmware) FIRMWARE=${2:?}; shift 2 ;;
    --share) SHARES+=("${2:?}"); shift 2 ;;
    --share-size) SHARE_SIZE=${2:?}; shift 2 ;;
    --print-xml) PRINT_XML=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

[[ -n "$HOST" ]] || { usage; die "--host is required"; }
[[ -n "$ISO" ]] || { usage; die "--iso is required (path to a NixOS installer ISO)"; }

for cmd in nix virt-install jq realpath; do
  need "$cmd"
done
[[ "$PRINT_XML" == "1" ]] || need virsh

[[ -f "$ISO" ]] || die "ISO not found: $ISO"
ISO=$(realpath "$ISO")
[[ -r "$ISO" ]] || die "ISO not readable: $ISO"
[[ "$ISO" == *,* ]] && die "ISO path contains a comma; virt-install cannot parse the CD-ROM device"

if [[ -z "$FLAKE" ]]; then
  FLAKE="${NIXDOTS_FLAKE:-}"
fi
if [[ -z "$FLAKE" ]]; then
  if command -v git >/dev/null 2>&1 && FLAKE=$(git rev-parse --show-toplevel 2>/dev/null); then
    :
  else
    FLAKE=$(pwd)
  fi
fi
[[ -d "$FLAKE" ]] || die "flake path not found: $FLAKE"
FLAKE=$(realpath "$FLAKE")
[[ -f "$FLAKE/flake.nix" ]] || die "not a flake directory (missing flake.nix): $FLAKE"
[[ -d "$FLAKE/hosts/$HOST" ]] || die "host not found: $FLAKE/hosts/$HOST"

case "$FIRMWARE" in
  auto|uefi|bios) ;;
  *) die "--firmware must be auto, uefi or bios" ;;
esac

case "$DISK_SIZE" in
  ''|*[!0-9]*) die "--disk-size must be an integer number of GiB" ;;
esac
DISK_SIZE=$((10#$DISK_SIZE))
case "$SHARE_SIZE" in
  ''|*[!0-9]*) die "--share-size must be an integer number of MiB" ;;
esac
# Bash arithmetic treats leading zeros as octal; force base 10 for user input.
SHARE_SIZE=$((10#$SHARE_SIZE))
(( SHARE_SIZE >= 16 )) || die "--share-size must be at least 16 MiB"
if [[ -n "$RAM" ]]; then
  case "$RAM" in
    ''|*[!0-9]*) die "--ram must be an integer number of MiB" ;;
  esac
  RAM=$((10#$RAM))
  (( RAM > 0 )) || die "--ram must be greater than zero"
else
  HOST_RAM_MIB=$(awk '/^MemTotal:/ { printf "%d", $2 / 1024 }' /proc/meminfo)
  [[ -n "$HOST_RAM_MIB" && "$HOST_RAM_MIB" -gt 0 ]] || die "could not detect host memory"
  RAM=$(( HOST_RAM_MIB / 2 ))
  (( RAM > 8192 )) && RAM=8192
  (( RAM > 0 )) || RAM=1024
fi
if [[ -n "$VCPUS" ]]; then
  case "$VCPUS" in
    ''|*[!0-9]*) die "--vcpus must be an integer" ;;
  esac
  VCPUS=$((10#$VCPUS))
  (( VCPUS > 0 )) || die "--vcpus must be greater than zero"
else
  HOST_VCPUS=$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc)
  [[ -n "$HOST_VCPUS" && "$HOST_VCPUS" -gt 0 ]] || die "could not detect host CPUs"
  VCPUS=$(( HOST_VCPUS / 2 ))
  (( VCPUS > 4 )) && VCPUS=4
  (( VCPUS > 0 )) || VCPUS=1
fi

info "Evaluating host settings for $HOST"
SETTINGS=$(nix_eval --json "$FLAKE#nixosConfigurations.${HOST}.config" --apply '
  c:
  let
    get = path: default:
      let
        v = builtins.foldl'"'"'
          (acc: name:
            if builtins.isAttrs acc && builtins.hasAttr name acc
            then builtins.getAttr name acc
            else null)
          c path;
      in if v == null then default else v;
  in {
    hostName = get [ "networking" "hostName" ] "nixos";
    secureboot = get [ "systemSettings" "boot" "secureboot" "enable" ] false;
    luks = get [ "systemSettings" "disko" "luks" "enable" ] false;
    tpm2 = get [ "systemSettings" "disko" "luks" "tpm2" ] false;
    systemdBoot = get [ "boot" "loader" "systemd-boot" "enable" ] false;
    lanzaboote = get [ "boot" "lanzaboote" "enable" ] false;
    grub = get [ "boot" "loader" "grub" "enable" ] false;
    grubEfi = get [ "boot" "loader" "grub" "efiSupport" ] false;
    canTouchEfi = get [ "boot" "loader" "efi" "canTouchEfiVariables" ] false;
    platform = get [ "nixpkgs" "hostPlatform" "system" ] "x86_64-linux";
    release = get [ "system" "nixos" "release" ] "unstable";
    kernel = get [ "boot" "kernelPackages" "kernel" "version" ] "unknown";
  }
') || die "failed to evaluate $FLAKE#nixosConfigurations.${HOST}"

SECUREBOOT=$(jq -r '.secureboot' <<<"$SETTINGS")
LUKS=$(jq -r '.luks' <<<"$SETTINGS")
TPM2=$(jq -r '.tpm2' <<<"$SETTINGS")
SYSTEMD_BOOT=$(jq -r '.systemdBoot' <<<"$SETTINGS")
LANZABOOTE=$(jq -r '.lanzaboote' <<<"$SETTINGS")
GRUB=$(jq -r '.grub' <<<"$SETTINGS")
GRUB_EFI=$(jq -r '.grubEfi' <<<"$SETTINGS")
CAN_TOUCH_EFI=$(jq -r '.canTouchEfi' <<<"$SETTINGS")
PLATFORM=$(jq -r '.platform' <<<"$SETTINGS")
RELEASE=$(jq -r '.release' <<<"$SETTINGS")
KERNEL=$(jq -r '.kernel' <<<"$SETTINGS")

for value in "$SECUREBOOT" "$LUKS" "$TPM2"; do
  [[ "$value" == "true" || "$value" == "false" ]] || die "could not parse host settings: $SETTINGS"
done

[[ "$PLATFORM" == "x86_64-linux" ]] || die "only x86_64-linux guests are supported (host platform: $PLATFORM)"

if [[ "$TPM2" == "true" && "$LUKS" != "true" ]]; then
  die "host has TPM2 enabled but LUKS disabled"
fi

DETECTED_FIRMWARE="uefi"
FIRMWARE_REASON="default (no BIOS-only boot loader detected)"
if [[ "$SECUREBOOT" == "true" ]]; then
  DETECTED_FIRMWARE="uefi"
  FIRMWARE_REASON="Secure Boot requires UEFI"
elif [[ "$LANZABOOTE" == "true" ]]; then
  DETECTED_FIRMWARE="uefi"
  FIRMWARE_REASON="Lanzaboote (UEFI)"
elif [[ "$SYSTEMD_BOOT" == "true" ]]; then
  DETECTED_FIRMWARE="uefi"
  FIRMWARE_REASON="systemd-boot (UEFI)"
elif [[ "$CAN_TOUCH_EFI" == "true" ]]; then
  DETECTED_FIRMWARE="uefi"
  FIRMWARE_REASON="boot.loader.efi.canTouchEfiVariables (UEFI)"
elif [[ "$GRUB" == "true" && "$GRUB_EFI" == "true" ]]; then
  DETECTED_FIRMWARE="uefi"
  FIRMWARE_REASON="GRUB with EFI support"
elif [[ "$GRUB" == "true" ]]; then
  DETECTED_FIRMWARE="bios"
  FIRMWARE_REASON="GRUB without EFI support"
fi

if [[ "$FIRMWARE" == "auto" ]]; then
  FIRMWARE="$DETECTED_FIRMWARE"
fi

if [[ "$FIRMWARE" == "bios" && "$SECUREBOOT" == "true" ]]; then
  die "host requires Secure Boot, which needs UEFI; refusing --firmware bios"
fi
if [[ "$FIRMWARE" != "$DETECTED_FIRMWARE" ]]; then
  warn "overriding detected firmware '$DETECTED_FIRMWARE' with '$FIRMWARE'"
fi

NAME="${NAME:-${HOST}-vm}"
DISK_PATH="/var/lib/libvirt/images/${NAME}.qcow2"
DISK_DIR=$(dirname "$DISK_PATH")
[[ -d "$DISK_DIR" ]] || die "disk directory does not exist: $DISK_DIR"
[[ "$DISK_PATH" == *,* ]] && die "domain name contains a comma; virt-install cannot parse the disk path"

PEN_LABEL="${HOST^^}-SHARES"
(( ${#PEN_LABEL} <= 16 )) || die "ext4 label is limited to 16 characters: $PEN_LABEL"
PEN_MOUNT="${TMPDIR:-/tmp}/$PEN_LABEL"

SHARE_DISK_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/nixdots"
SHARE_DISK="$SHARE_DISK_DIR/${NAME}-shares.img"
SHARE_STAGE="$SHARE_DISK_DIR/${NAME}-shares"
[[ "$SHARE_DISK" == *,* ]] && die "share disk path contains a comma; virt-install cannot parse it"
mkdir -p "$SHARE_DISK_DIR" "$SHARE_STAGE"
stage_shares
if [[ -e "$SHARE_DISK" ]]; then
  info "Reusing existing share disk: $SHARE_DISK (VM edits kept; remove it to repopulate from --share)"
else
  build_share_disk "$SHARE_DISK"
fi

# A leftover NVRAM from an undefined-but-not-purged domain can already have
# Secure Boot keys enrolled, which would defeat the Setup Mode guarantee.
NVRAM_FILE="/var/lib/libvirt/qemu/nvram/${NAME}_VARS.fd"
if [[ "$CONNECT" == "qemu:///system" && "$FIRMWARE" == "uefi" && -e "$NVRAM_FILE" ]]; then
  warn "existing NVRAM found: $NVRAM_FILE"
  warn "it may contain enrolled keys; remove it for a fresh Setup Mode guest"
fi

if [[ "$PRINT_XML" != "1" ]]; then
  if ! virsh -c "$CONNECT" uri >/dev/null 2>&1; then
    die "cannot connect to libvirt at $CONNECT"
  fi
  if virsh -c "$CONNECT" dominfo "$NAME" >/dev/null 2>&1; then
    die "domain '$NAME' already exists; choose --name or remove it with: virsh -c $CONNECT undefine --nvram $NAME"
  fi
fi

if [[ -r /dev/kvm && -w /dev/kvm ]]; then
  VIRT_ARGS=(--virt-type kvm --cpu host-passthrough)
else
  warn "/dev/kvm is not available; falling back to TCG (slow)"
  VIRT_ARGS=(--virt-type qemu --cpu max)
fi

if [[ -e "$DISK_PATH" ]]; then
  need qemu-img
  DISK_FORMAT=$(qemu-img info --output=json "$DISK_PATH" 2>/dev/null | jq -r '.format // empty' || true)
  if [[ -n "$DISK_FORMAT" ]]; then
    DISK_ARGS=(--disk "path=$DISK_PATH,format=$DISK_FORMAT,bus=virtio,boot.order=2")
  else
    DISK_ARGS=(--disk "path=$DISK_PATH,bus=virtio,boot.order=2")
  fi
  info "Reusing existing disk image: $DISK_PATH"
else
  DISK_ARGS=(--disk "path=$DISK_PATH,size=$DISK_SIZE,format=qcow2,bus=virtio,boot.order=2")
fi

# Explicit per-device orders keep the share disk out of the boot sequence.
BOOT_DEVS="menu=on"

ARGS=(
  --connect "$CONNECT"
  --name "$NAME"
  --memory "$RAM"
  --vcpus "$VCPUS"
  --osinfo linux2024
  --machine q35
  "${VIRT_ARGS[@]}"
  "${DISK_ARGS[@]}"
  --network "$NETWORK"
  --noautoconsole
)

if [[ "$FIRMWARE" == "uefi" ]]; then
  ARGS+=(--boot "firmware=efi,firmware.feature0.name=secure-boot,firmware.feature0.enabled=$([[ "$SECUREBOOT" == "true" ]] && echo yes || echo no),firmware.feature1.name=enrolled-keys,firmware.feature1.enabled=no,${BOOT_DEVS}")
  if [[ "$SECUREBOOT" == "true" ]]; then
    # OVMF's secure image requires SMM, libvirt usually adds it automatically,
    # but make it explicit so the Setup Mode guest is reproducible.
    ARGS+=(--features smm.state=on)
  fi
else
  ARGS+=(--boot "firmware=bios,${BOOT_DEVS}")
fi

if [[ "$TPM2" == "true" ]]; then
  # Persistent emulated TPM 2.0. State lives under /var/lib/libvirt/swtpm/<uuid>
  # so PCR 7 survives reboots and LUKS can be sealed to it.
  ARGS+=(--tpm "backend.type=emulator,backend.version=2.0,backend.persistent_state=yes,model=tpm-crb")
else
  # virt-install may add a TPM automatically for UEFI guests, disable it so the
  # VM matches a host that does not use TPM2.
  ARGS+=(--tpm none)
fi

# A normal (non-transient) CD-ROM device: unlike --cdrom, virt-install keeps
# this in the persistent domain XML, so the installer ISO is still attached
# and bootable after a reboot. The boot menu lets you pick the disk once the
# system is installed.
ARGS+=(--disk "path=$ISO,device=cdrom,bus=sata,readonly=on,boot.order=1")
# Writable share disk labelled <HOST>-SHARES. Changes stay inside the guest.
ARGS+=(--disk "path=$SHARE_DISK,format=raw,bus=virtio")

share_args

info "Host $HOST: secureboot=$SECUREBOOT tpm2=$TPM2 luks=$LUKS kernel=$KERNEL release=$RELEASE"
info "Firmware: $FIRMWARE ($FIRMWARE_REASON)"
if [[ "$SECUREBOOT" == "true" ]]; then
  info "Secure Boot: OVMF secure firmware with blank NVRAM (Setup Mode, no keys enrolled)"
fi

if [[ "$PRINT_XML" == "1" ]]; then
  virt-install "${ARGS[@]}" --dry-run --print-xml
  exit 0
fi

info "Creating VM '$NAME' (disk: $DISK_PATH, boot ISO: $ISO, share disk: $SHARE_DISK [$PEN_LABEL], ram: ${RAM} MiB, vcpus: $VCPUS)"
virt-install "${ARGS[@]}"

cat <<EOF

VM '$NAME' created and started.

Detected host settings:
  secure boot: $SECUREBOOT
  tpm2:        $TPM2
  luks:        $LUKS
  firmware:    $FIRMWARE ($FIRMWARE_REASON)
  resources:   ${RAM} MiB RAM, $VCPUS vCPU
  disk:        $DISK_PATH (guest device: /dev/vda)

Next step:
  Open the VM with: virsh -c $CONNECT console $NAME
  or in Virtual Machine Manager.

  mkdir -p "$PEN_MOUNT"
  mount /dev/disk/by-label/$PEN_LABEL "$PEN_MOUNT"

  Shared paths:
EOF

if (( ${#SHARE_TAGS[@]} > 0 )); then
  for tag in "${SHARE_TAGS[@]}"; do
    cat <<EOF
  "$PEN_MOUNT/$tag"
EOF
  done
else
  cat <<EOF
  (no --share paths were given; the disk is empty)
EOF
fi
