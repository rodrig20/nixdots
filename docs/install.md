## Configuring a host

### How modules are enabled

Most modules expose an `enable` option under `systemSettings.*` or `userSettings.*`; a few also take values (hostname, kernel, mount points, credentials). Hosts turn on only what they need in `hosts/<host>/configuration.nix`. Replace `<host>` and `<user>` with the values from that file:

```nix
systemSettings = { desktop.enable = true; audio.enable = true; ... };

home-manager.users.<user>.userSettings = {
  shell.enable = true;
  programs.noctalia.enable = true;
  ...
};
```

Packages and apps live in one module each, so you can install them individually.

### Adding a machine

1. Create `hosts/<host>/configuration.nix` and `hosts/<host>/hardware.nix` (detected kernel modules plus the `hardware.pc` vendor knobs). Hosts without disko import the generated `hardware-configuration.nix` instead (see [Disk layout and impermanence](#disk-layout-and-impermanence)).
2. If `systemSettings.agenix.enable = true`, create `secrets/<host>-root-password.age` and `secrets/<host>-<user>-password.age` (see [Password secrets](#password-secrets-agenix)); `agenix-rules.nix` picks them up automatically.
3. Enable only the modules that machine needs.
4. Run `sudo nixos-rebuild switch --flake .#<host>`; the flake auto-detects it.

### Hardware abstraction

Vendor knobs live in `hosts/<host>/hardware.nix`, together with the detected kernel modules:

```nix
hardware.pc = { cpuVendor = "intel"; gpuVendor = "igpu_intel"; };
```

Both values default to `"other"` when unset, so a new host evaluates without vendor-specific tweaks. `modules/system/hardware/cpu/*.nix` and `gpu/*.nix` apply settings via `mkIf` based on `hardware.pc`.

## Storage, encryption and secrets

### Disk layout and impermanence

`hosts/<host>/disko.nix` declares the disk layout: a GPT with an EFI partition (`/boot`), swap (also `boot.resumeDevice`) and one btrfs partition with the subvolumes `root`, `persistent`, `home` and `nix`. Mount options (`compress=zstd:3,noatime`) are declared there, so disko hosts skip `systemSettings.btrfs`.

With impermanence enabled, the root is wiped the native btrfs way. `modules/system/impermanence.nix` runs a `wipe-root` service in the systemd initrd: it moves the current `root` subvolume to `old_roots/<timestamp>` (older than 30 days is deleted) and creates a fresh `root` before `sysroot.mount`. As a result, `/`, `/etc` and `/var` are wiped on every reboot, while `/home`, `/nix` and `/persistent` survive.

Without impermanence, no wipe service is installed and the same subvolumes are simply mounted. What survives a reboot is declared with [impermanence](https://github.com/nix-community/impermanence), gated by `systemSettings.impermanence.enable` and `systemSettings.impermanence.persistentStoragePath` (default `/persistent`).

`nixos-generate-config` produces a `hardware-configuration.nix` with kernel modules **and** `fileSystems`/`swapDevices`. On disko hosts, only the detection bits belong in `hosts/<host>/hardware.nix`; the generated file is **not committed and not imported**, so regenerating it cannot reintroduce conflicting mounts. On a host without disko, import the generated file instead and let it own `fileSystems`/`swapDevices`.

Persistence is distributed. Each module declares the state it needs, but only when both impermanence and the module itself are enabled. Hosts without impermanence are not affected. The pattern used across `modules/system/` is:

```nix
config = lib.mkIf cfg.enable {
  # ... the module's regular settings ...

  # Impermanence: <why this path must survive a reboot>.
  environment.persistence.${config.systemSettings.impermanence.persistentStoragePath} =
    lib.mkIf config.systemSettings.impermanence.enable {
      directories = [ "/var/lib/example" ];
      files = [ "/etc/example.conf" ];
    };
};
```

State kept across reboots, by module:

| Module | Persisted state |
|---|---|
| `storage/impermanence` | `/etc/machine-id`, `/var/log`, `/var/lib/nixos`, `/var/lib/systemd/coredump` |
| `hardware` | `/var/lib/bluetooth` (paired devices) |
| `networking` | `/etc/NetworkManager/system-connections`; SSH host keys only while `services.openssh.enable` |
| `boot/secureboot` | `/var/lib/sbctl` (Secure Boot keys, needed to boot in user mode) |
| `services/ollama` | `/var/lib/ollama` (pulled models; static `ollama` user so systemd does not migrate the bind mount to `/var/lib/private/ollama`) |
| `virtualisation/libvirt` | `/var/lib/libvirt` (imperative VMs) |
| `desktop` | `/var/lib/colord` only while `services.colord.enable` |

The host enables both gates in `hosts/<host>/configuration.nix` and imports `./disko.nix`:

```nix
imports = [ ./hardware.nix ./disko.nix ];

systemSettings = {
  disko = {
    enable = true;
    # Per-host encryption choice (defaults: both false):
    # luks.enable = true;
    # luks.tpm2 = true; # requires luks.enable
  };
  impermanence.enable = true;
};
```

No UUID or device is hardcoded. disko declares `disko.devices` for the whole disk, and the wipe service derives its device from `config.fileSystems."/".device`. The persistent subvolume name must match its mount point: `persistent` is mounted at `/persistent`. `hosts/<host>/disko.nix` takes `device` as an argument with a placeholder default (`/dev/disk/by-id/DISKO_DEVICE`), so flake evaluation works without a disk. Running its disko script without `--argstr device` fails loudly.

### LUKS and TPM2

`systemSettings.disko.luks.enable` wraps the btrfs partition (root/persistent/home/nix) in LUKS named `cryptroot`; `/boot` and swap stay plaintext. `systemSettings.disko.luks.tpm2` is independent per host but requires LUKS. Both default to `false`, so existing hosts are unchanged.

The manual install passes the LUKS passphrase to disko through `--argstr passwordFile "$LUKS_KEY"`. The passphrase file lives on the keys USB and is never stored in the repo.

With `systemSettings.disko.luks.tpm2`, crypttab gets `tpm2-device=auto,tpm2-pcrs=7`. PCR 7 tracks the Secure Boot state. Fresh keys are still in Setup Mode during the install, so the TPM2 token cannot be enrolled then. Leaving Setup Mode changes PCR 7 and would make the token unusable on the next boot. Enrollment waits until Secure Boot is enabled and the first login succeeds.

Measured boot is opt-in via `systemSettings.boot.secureboot.measuredBoot.enable` (it requires Secure Boot and `luks.tpm2`). It uses `systemd-pcrlock`/Lanzaboote instead of a fixed PCR7 value, so crypttab gets `tpm2-device=auto,tpm2-pcrlock=/var/lib/systemd/pcrlock.json`. The default PCRs are `[ 0 4 7 ]`; override `measuredBoot.pcrs` if needed (PCRs 1–3 can be flaky on some hardware). Lanzaboote allows at most 4 boot generations with measured boot, so `configurationLimit` is forced to 4. On ephemeral-root hosts, `/var/lib/pcrlock.d` and `/var/lib/systemd/pcrlock.json` are added to persistence.

Check TPM support before enabling it:

```bash
/run/current-system/systemd/lib/systemd/systemd-pcrlock is-supported
```

Auto-unlock adds roughly 0.2 to 1 s to boot. Encryption itself costs a few percent I/O on CPUs with AES-NI, more without it. Without TPM2, boot waits for the passphrase prompt.

If firmware or keys change later, re-seal manually (measured boot uses the pcrlock policy; plain TPM2 uses PCR7). Keep the passphrase as recovery, and add `--tpm2-with-pin=true` on attended machines:

```bash
# Plain TPM2 / PCR7
sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 /dev/disk/by-partlabel/root

# Measured boot / pcrlock
sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto \
  --tpm2-pcrlock=/var/lib/systemd/pcrlock.json /dev/disk/by-partlabel/root
```

### Password secrets (agenix)

`/etc/shadow` lives on the wiped root subvolume, so passwords come from two encrypted secrets instead. Their names are derived by `modules/system/agenix.nix` from `config.networking.hostName` and `config.systemSettings.users.name`:

| Secret | Feeds | Recipient in `agenix-rules.nix` |
|---|---|---|
| `secrets/<host>-root-password.age` | `users.users.root.hashedPasswordFile` | `age` |
| `secrets/<host>-<user>-password.age` | `users.users.<user>.hashedPasswordFile` | `age` |

`agenix-rules.nix` discovers every existing `secrets/*.age`, so a new host only needs its two `.age` files; no rule edit is required. All secrets use the same agenix identity file. To change a password:

```bash
openssl passwd -6
echo '<hash>' | nix run github:ryantm/agenix -- -e secrets/<host>-root-password.age
echo '<hash>' | nix run github:ryantm/agenix -- -e secrets/<host>-<user>-password.age
```

`passwd` alone is not enough because `/etc/shadow` is wiped on every boot. During the manual install, the agenix identity file is staged at `$IDENTITY` (from `--identity`) before `nixos-install`, and `/home` stays mounted in the initrd (`neededForBoot = true`). That lets agenix decrypt the secrets during activation and `users` write the hashes in the same run. The install uses `--no-root-password`, so no password is asked afterwards.

## Fresh install

Installation is **DESTRUCTIVE**. The supported path is `scripts/install-host.sh` (`nix run .#install`), which partitions the target disk with disko, stages the agenix key, copies the repo, installs NixOS and verifies password hashes before reboot.

### 0. Prepare

1. Back up the target disk.
2. Prepare a NixOS installer USB and a second USB (or data partition) with this repo (`nixdots/`), your agenix identity file, and, if the host uses LUKS, a file with the LUKS passphrase.
3. If the host uses Secure Boot, boot the installer in UEFI **Setup Mode** (keys cleared). The installer must not already contain `/var/lib/sbctl/keys`.
4. Note the target disk (`/dev/disk/by-id/...`).

### 1. In the installer

Boot the NixOS ISO, mount the data stick, then run the installer:

```bash
lsblk -f
sudo mkdir -p /run/media/keys
sudo mount /dev/disk/by-label/<LABEL_USB_B> /run/media/keys

sudo nix --extra-experimental-features "nix-command flakes" run \
  path:/run/media/keys/nixdots#install -- \
  --host <host> \
  --disk /dev/disk/by-id/<id-do-nvme> \
  --identity /run/media/keys/agenix-identity.txt \
  --luks /run/media/keys/luks.key
```

Notes:
- `--luks` is only needed when the host has `systemSettings.disko.luks.enable = true`; omit it to be prompted.
- `--disk` can be omitted to pick a disk interactively.
- The script refuses to continue when `/home` is not marked `neededForBoot` (agenix needs the key during activation).
- For Secure Boot hosts it runs `sbctl create-keys` and `sbctl enroll-keys --microsoft` before `nixos-install`.


### 2. First boot

1. Reboot. If the host uses Secure Boot, enable it in firmware.
2. Log in with the password from the agenix secret. If TPM2 is enabled, LUKS will ask for the passphrase once.
3. After Secure Boot is active, enroll TPM2 (use the pcrlock command when measured boot is enabled):

```bash
# Plain TPM2 / PCR7
sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 /dev/disk/by-partlabel/root

# Measured boot / pcrlock
sudo systemd-cryptenroll --tpm2-device=auto \
  --tpm2-pcrlock=/var/lib/systemd/pcrlock.json /dev/disk/by-partlabel/root
```

On the first boot, the disko `root` subvolume moves to `old_roots/` and a fresh one is created (kept for 30 days). This is expected.

## Testing a host in a VM

`scripts/create-vm.sh` creates a libvirt/QEMU VM that mirrors the selected host (UEFI/BIOS, Secure Boot in Setup Mode, TPM2/swtpm when enabled) without changing `hosts/`.

```bash
./scripts/create-vm.sh --host <host> \
  --iso /path/to/nixos-installer.iso \
  --share /path/to/nixdots:nixdots \
  --share /path/to/agenix-identity.txt:agenix-key
```

Notes:
- `--iso` is required. The VM disk is `/var/lib/libvirt/images/<name>.qcow2` (40 GiB by default; `--disk-size <GiB>`). RAM/vCPUs default to half the host, capped at 8192 MiB/4 vCPUs (`--ram`, `--vcpus`).
- Each `--share <path>[:tag]` is copied into a writable ext4 disk labelled `<HOST>-SHARES` (e.g. `NIXYO-SHARES`). Edits stay in that disk, not on the host. The disk is reused if it already exists; delete `~/.cache/nixdots/<name>-shares.img` to repopulate it.
- The installer ISO stays attached as a persistent CD-ROM and boots first. Pick the installed disk from the boot menu (Esc). Eject with `virsh -c qemu:///system change-media <name> sda --eject --config`.

In the NixOS installer, mount the share disk and run the installer with `--vm` (adds virtio drivers/a generic kernel in a throwaway copy; keeps the host's Secure Boot/LUKS/TPM2 settings):

```bash
mkdir -p /tmp/nixyo-SHARES
mount /dev/disk/by-label/NIXYO-SHARES /tmp/nixyo-SHARES

nix --extra-experimental-features "nix-command flakes" run \
  path:/tmp/nixyo-SHARES/nixdots#install -- \
  --host nixyo --disk /dev/vda --vm
```

- Use `path:` to avoid Nix's “not owned by current user” error for copied Git checkouts.
- With Secure Boot, do not reboot between `sbctl enroll-keys` and the end of `nixos-install`. After the first boot in User Mode, enroll TPM2 (see [LUKS and TPM2](#luks-and-tpm2)).
- To start over: `virsh -c qemu:///system undefine --nvram <name>` and remove `/var/lib/libvirt/images/<name>.qcow2`.

## Deploy

```bash
sudo nixos-rebuild switch --flake .#<host>
# or, with systemSettings.nh enabled (NH_FLAKE points at this repo):
sudo nh os switch
```

## Project templates

`flake.nix` exposes flake templates for scaffolding new standalone projects:

```bash
nix flake init -t .#base          # local
nix flake init -t github:rodrig20/nixdots#base   # from anywhere
```

Currently available:

| Template | Purpose |
|---|---|
| `base` | Minimal `flake.nix` (`nixpkgs` input + empty `devShells.default`) with a `.envrc` for direnv; extend it as you go |
| `python` | Python 3.12 with `uv`, `ruff`, `mypy`, `pytest`, `debugpy`, optional `poetry` |
| `rust` | Rust with `cargo`, `rust-analyzer`, `rustfmt`, `clippy`, `cargo-audit`, `cargo-tarpaulin` |
| `c` | C/C++ with `clang`, `cmake`, `clangd`, `clang-format`, `gdb`, `lldb`, `bear` |
| `latex` | LaTeX with `texlive`, `latexmk`, `latexindent`, `chktex`, `texlab`, `biber` |
| `docker` | Docker with `docker`, `docker-compose`, `buildx`, `dive`, `hadolint`, `crane`, `skopeo` |
| `android` | Android with SDK, `Gradle`, `Kotlin`, `ktlint`, `detekt`, `kotlin-language-server` |
| `node` | Node.js 22 with `pnpm`, `biome`, `typescript`, `typescript-language-server`, `vitest` |
| `nix` | Nix with `nil`, `nixpkgs-fmt`, `statix`, `nixos-options`, `nixpkgs-review` |

Each generated project is a single self-contained `flake.nix` with no pre-defined structure. It ships a `.envrc` for **direnv** (enabled via `userSettings.programs.direnv`): `cd` into the project and its devShell packages join your *current* shell (zsh aliases, starship, fzf stay intact). Authorize it once per project with `direnv allow`.

## Binary cache

Local store paths are published to a self-hosted cache on GHCR, so rebuilds download them instead of recompiling. No third-party cache is involved.

- **Publish**: `.github/workflows/publish-cache.yml` runs the `nixcache-oci` pipeline (`lib/cache/builder.sh`) on every push to `main` that can change the closure. It builds the flake outputs, keeps only paths that no upstream cache signs, signs them with `NIX_SIGNING_KEY` and uploads them as OCI blobs to `ghcr.io/rodrig20/nixdots/nix-cache`. `.github/workflows/gc-cache.yml` prunes the index weekly with a 30-day retention period. The scheduled `auto-update` publishes through this pipeline after its commit. A push using `GITHUB_TOKEN` does not trigger other workflows, so this step keeps the cache current.
- **CI**: `pr-check.yml` and `auto-update.yml` start the same proxy for the job (`start_self_substituter` -> builds -> `stop_self_substituter`). PRs and the daily update then download previously published paths instead of rebuilding them. The proxy pulls anonymously from the public package, with no token. If the cache is missing or empty, lookups return 404 and Nix falls back to `cache.nixos.org` as before.
- **Consume**: `systemSettings.nixcache.enable` (`modules/system/nixcache.nix`) runs `services.nixcache-proxy`. It exposes the GHCR index as a substituter on `localhost:37515` and streams NARs from the registry. The public key is pinned in `flake.nix` `nixConfig`, so CI and NixOS trust the same signatures.

One-time setup:

1. Generate the key pair and store the secret on GitHub (Settings -> Secrets and variables -> Actions -> `NIX_SIGNING_KEY`); the public half is already pinned in `flake.nix`.
   ```bash
   nix key generate-secret --key-name rodrig20-nixdots   # -> NIX_SIGNING_KEY secret
   ```
2. After the first publish run, set the package `ghcr.io/rodrig20/nixdots/nix-cache` to **Public** so the proxy can pull it anonymously.
