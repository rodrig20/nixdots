# Run proxy/main.py on the CI runner so previous uploads are reused, not rebuilt.

# ── Self-substituter ──────────────────────────────────────────────────

# Our nix.conf entries live in a marked block so repeated starts replace it
# instead of appending duplicates, and stop removes only what we added.
self_substituter_strip() {
    local nix_conf="$1"
    [[ -f "$nix_conf" && -w "$nix_conf" ]] || return 0
    sed -i '/^# >>> nixcache self-substituter >>>$/,/^# <<< nixcache self-substituter <<<$/{d}' "$nix_conf"
}

self_substituter_configure() {
    local nix_conf="$1"
    local pub_key="${2:-}"

    touch "$nix_conf"
    # Appending to a file without a trailing newline would glue our marker
    # onto the last existing setting and corrupt nix.conf.
    if [[ -s "$nix_conf" ]] && [[ "$(tail -c1 "$nix_conf" | wc -l)" -eq 0 ]]; then
        printf '\n' >> "$nix_conf"
    fi
    self_substituter_strip "$nix_conf"

    {
        printf '# >>> nixcache self-substituter >>>\n'
        printf 'extra-substituters = http://127.0.0.1:37515\n'
        printf 'extra-trusted-substituters = http://127.0.0.1:37515\n'
        if [[ -n "$pub_key" ]]; then
            printf 'extra-trusted-public-keys = %s\n' "$pub_key"
        fi
        printf '# <<< nixcache self-substituter <<<\n'
    } >> "$nix_conf"
}

# start_self_substituter: start the proxy on the CI runner so Nix can pull
# previously-cached paths from our own GHCR cache instead of rebuilding them.
start_self_substituter() {
    info "Starting self-substituter to reuse previously cached builds"

    # NIXCACHE_ROOT is set by lib/cache/builder.sh when it sources us.
    local proxy_script
    proxy_script="${NIXCACHE_ROOT}/proxy/main.py"
    if [[ ! -f "$proxy_script" ]]; then
        info "Proxy script not found at $proxy_script, skipping self-substitution"
        return 0
    fi

    # NIXCACHE_UPSTREAM="": skip proxy's internal upstream fallback. Nix
    # already queries cache.nixos.org and the flake's other substituters
    # directly in parallel, so the proxy blocking on an upstream HTTP call
    # per miss just serializes what Nix would otherwise do concurrently.
    NIXCACHE_REPO="$NIXCACHE_REPO" \
    NIXCACHE_PORT=37515 \
    NIXCACHE_LISTEN=127.0.0.1 \
    NIXCACHE_UPSTREAM="" \
    GITHUB_TOKEN="${GITHUB_TOKEN:-${GH_TOKEN:-}}" \
        python3 "$proxy_script" &
    SELF_PROXY_PID=$!

    # Wait for it to be ready
    local ready=false
    for i in $(seq 1 15); do
        if curl -fs --max-time 2 http://127.0.0.1:37515/nix-cache-info >/dev/null 2>&1; then
            ready=true
            break
        fi
        sleep 1
    done

    if [[ "$ready" == "true" ]]; then
        info "Self-substituter running (pid=$SELF_PROXY_PID)"
        # Configure Nix to use our own cache during builds.
        # Try system config first, fall back to user config.
        local nix_conf="/etc/nix/nix.conf"
        if [[ ! -w "$nix_conf" ]] && [[ ! -w "$(dirname "$nix_conf")" ]]; then
            nix_conf="${HOME}/.config/nix/nix.conf"
            mkdir -p "$(dirname "$nix_conf")"
        fi

        # Trust our own signing key so Nix will accept signed NARs served
        # by the proxy. Without this, require-sigs rejects them and we'd
        # rebuild everything on every run instead of substituting.
        local pub_key=""
        if [[ -n "${NIXCACHE_SIGNING_KEY_FILE:-}" ]] && [[ -f "$NIXCACHE_SIGNING_KEY_FILE" ]]; then
            pub_key=$(nix key convert-secret-to-public < "$NIXCACHE_SIGNING_KEY_FILE" 2>/dev/null || true)
        fi
        self_substituter_configure "$nix_conf" "$pub_key"
        info "Configured self-substituter in $nix_conf"
        if [[ -n "$pub_key" ]]; then
            info "Trusted own public key: $pub_key"
        fi
    else
        info "Self-substituter failed to start, continuing without it"
        kill "$SELF_PROXY_PID" 2>/dev/null || true
        SELF_PROXY_PID=""
    fi
}
stop_self_substituter() {
    if [[ -n "${SELF_PROXY_PID:-}" ]]; then
        kill "$SELF_PROXY_PID" 2>/dev/null || true
        info "Self-substituter stopped"
    fi
    # CI calls this in a fresh shell (only $SELF_PROXY_PID survives via
    # GITHUB_ENV), so derive the same path instead of relying on state.
    local nix_conf="/etc/nix/nix.conf"
    if [[ ! -w "$nix_conf" ]] && [[ ! -w "$(dirname "$nix_conf")" ]]; then
        nix_conf="${HOME}/.config/nix/nix.conf"
    fi
    self_substituter_strip "$nix_conf"
}
