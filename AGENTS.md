# AGENTS.md

Quick orientation for new agent sessions in this repository.

## What this is

- Personal NixOS flake for multiple machines (`flake.nix`, `nixos-unstable`).
- Hosts are auto-discovered: every directory under `hosts/` becomes a `nixosConfigurations.<name>` output.
- Shared modules are auto-imported from `modules/system/` and `modules/user/` via `lib/import-dir.nix`.

## Repo map

- `flake.nix` — entry point; wires inputs, host outputs, Home Manager, disko, impermanence, agenix, stylix, nix-index.
- `hosts/<host>/` — one machine per directory. Common files: `configuration.nix`, `hardware.nix`, `disko.nix`.
- `modules/system/` — NixOS modules, gated by `systemSettings.*` options (usually `*.enable`).
- `modules/user/` — Home Manager modules, gated by `userSettings.*` options (usually `programs.<name>.enable`).
- `config/` — static dotfiles/config symlinked into `~/.config` by modules.
- `lib/import-dir.nix` — recursive `.nix` importer used by module trees.
- `scripts/` — maintenance/install scripts (notably `generate-wiki.sh`, `install-host.sh`).
- `docs/` — documentation sources (wiki source of truth lives here / in Nix files).
- `secrets/` + `agenix-rules.nix` — agenix-encrypted secrets and recipients.
- `templates/`, `proxy/`, `overrides/` — flake template, cache/proxy tooling, input package overrides.

## How changes are usually made

- **New machine:** add `hosts/<new-host>/` with `configuration.nix`, `hardware.nix`, and (when used) `disko.nix`; `flake.nix` picks it up automatically.
- **New system feature/module:** add a `.nix` file under `modules/system/` (it is auto-imported). Expose an option under `systemSettings.*` and enable it in the target host config.
- **New user/Home Manager feature:** add a `.nix` file under `modules/user/` (auto-imported, except `default.nix`/`home.nix`). Expose an option under `userSettings.*` and enable it in the host's `home-manager.users.<name>.userSettings`.
- **Host-specific choices:** edit `hosts/<host>/configuration.nix` (and hardware/disko files as needed). Prefer toggling existing module options over ad-hoc config.
- Follow existing patterns in nearby modules: small, self-contained modules; `lib.mkEnableOption`/`lib.mkOption`; `config = lib.mkIf cfg.enable { ... };`.

## Useful commands

```sh
# List flake outputs / hosts
nix flake show

# Apply a host configuration (pick a host from hosts/)
sudo nixos-rebuild switch --flake .#<host>

# If nh is enabled and configured for the host
sudo nh os switch

# Generate wiki pages locally (requires python3)
nix shell nixpkgs#python3 --command bash scripts/generate-wiki.sh /tmp/wiki-out
```

## Docs workflow

- Long-form docs are published to the GitHub wiki, but the wiki pages are generated.
- **Do not** hand-edit generated wiki output (`wiki-out/` or the wiki repo). Edit the source instead: `docs/*.md`, Nix module files, or `scripts/generate-wiki.sh`.
- `scripts/generate-wiki.sh` builds wiki content from the repo; `.github/workflows/update-wiki.yml` publishes it on pushes to `main` for relevant paths.

## Guardrails

- `scripts/install-host.sh` / the `.#install` app is **destructive** (disko partition/format + install). Do not run or modify it casually; follow `docs/install.md`.
- Do not commit real disk-encryption material (`luks.key` is intentionally not tracked). `secrets/*.age` files are agenix-encrypted and are meant to be tracked; handle secret changes carefully.
- Keep changes consistent with existing module/option naming and host structure.
- `TODO.md` convention: mark completed items `[x]`; a scheduled workflow prunes completed lines.
- There may be local/generated artifacts in the worktree (e.g. `result*`, VM images); avoid touching them unless the task requires it.
