#!/usr/bin/env bash
# Build, filter and upload a Nix binary cache to GHCR (OCI).
#
# Entry point only: shared defaults and info/err, then sources lib/cache/*.sh
# (one file per responsibility, the map lives in the README). Derived from
# cmspam/nixcache-oci @ 838bed6046ff2f0428b49485ebd07269cd0fc399 and split into
# files locally, so re-syncing means re-applying that split by hand.
#
# Design: each locally-built NAR becomes an OCI blob, each store path a tagged
# manifest, and a "cache-index" tag maps store hashes to those manifests.
# Upstream-available paths are never uploaded.
set -euo pipefail

# Repo root, derived from this file's location (used by every sourced part).
NIXCACHE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CACHE_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ── Shared defaults ────────────────────────────────────────────────────

# Keep this in sync with proxy/config.py and modules/system/nix/nixcache.nix:
# all three describe the same public GHCR package (the cmspam input above is
# only the upstream the tooling was split from, not where our NARs are stored).
: "${NIXCACHE_REPO:=rodrig20/nixdots}"
: "${NIXCACHE_REGISTRY:=ghcr.io}"
: "${NIXCACHE_SIGNING_KEY_FILE:=}"
: "${NIXCACHE_WORK_DIR:=$(mktemp -d)}"
: "${NIXCACHE_CONFIG_DIR:=config}"
: "${NIXCACHE_UPSTREAM_CACHES:=https://cache.nixos.org}"
: "${NIXCACHE_IMAGE:=${NIXCACHE_REGISTRY}/${NIXCACHE_REPO}/nix-cache}"

# Filled by find_locally_built_paths, used by the pipeline summary.
: "${CLOSURE_PATH_COUNT:=0}"

CACHE_DIR="${NIXCACHE_WORK_DIR}/cache"

info() { echo ">>> $*" >&2; }
err()  { echo "!!! $*" >&2; }

# ── Implementation ─────────────────────────────────────────────────────

source "$CACHE_LIB_DIR/oci.sh"
source "$CACHE_LIB_DIR/paths.sh"
source "$CACHE_LIB_DIR/export.sh"
source "$CACHE_LIB_DIR/index.sh"
source "$CACHE_LIB_DIR/substituter.sh"
source "$CACHE_LIB_DIR/pipeline.sh"
