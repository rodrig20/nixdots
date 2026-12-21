"""Offline tests for the binary-cache tooling in lib/cache/ and proxy/.

No network, no Nix daemon: registry calls are stubbed and the shell helpers
run with fake `date`/`curl`. Run with:

    nix --accept-flake-config shell nixpkgs#python3 nixpkgs#jq --command \
      python3 -m unittest discover -s tests -v
"""

import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.error
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
PROXY = ROOT / "proxy"
CACHE_LIB = ROOT / "lib" / "cache"

sys.path.insert(0, str(PROXY))

import config  # noqa: E402
import index as proxy_index  # noqa: E402
import server  # noqa: E402


def clean_env(**overrides):
    env = {"PATH": os.environ.get("PATH", ""), "HOME": "/home/testuser"}
    env.update({key: str(value) for key, value in overrides.items()})
    return env


def config_snapshot(**overrides):
    code = """
import json, config
print(json.dumps({
    "REPO": config.REPO,
    "REGISTRY": config.REGISTRY,
    "PORT": config.PORT,
    "LISTEN_ADDR": config.LISTEN_ADDR,
    "GITHUB_TOKEN": config.GITHUB_TOKEN,
    "INDEX_DIR": str(config.INDEX_DIR),
    "INDEX_TTL": config.INDEX_TTL,
    "UPSTREAM_CACHES": config.UPSTREAM_CACHES,
}))
"""
    result = subprocess.run(
        [sys.executable, "-c", code],
        cwd=PROXY,
        env=clean_env(**overrides),
        capture_output=True,
        text=True,
        check=True,
    )
    return json.loads(result.stdout)


def run_bash(script, **overrides):
    return subprocess.run(
        ["bash", "-c", script],
        cwd=ROOT,
        env=clean_env(**overrides),
        capture_output=True,
        text=True,
    )


def parse_pairs(result):
    return dict(line.split("=", 1) for line in result.stdout.splitlines())


class ConfigDefaults(unittest.TestCase):
    def test_defaults_match_the_other_cache_settings(self):
        values = config_snapshot()
        self.assertEqual(values["REPO"], "rodrig20/nixdots")
        self.assertEqual(values["REGISTRY"], "ghcr.io")
        self.assertEqual(values["PORT"], 37515)
        self.assertEqual(values["LISTEN_ADDR"], "127.0.0.1")
        self.assertEqual(values["GITHUB_TOKEN"], "")  # GHCR pull is anonymous
        self.assertEqual(values["INDEX_TTL"], 300)
        self.assertEqual(values["UPSTREAM_CACHES"], ["https://cache.nixos.org"])
        self.assertEqual(
            values["INDEX_DIR"],
            "/home/testuser/.cache/nixcache-proxy/rodrig20--nixdots",
        )

    def test_environment_overrides(self):
        values = config_snapshot(
            NIXCACHE_REPO="acme/cache",
            NIXCACHE_REGISTRY="reg.example",
            NIXCACHE_PORT="5000",
            NIXCACHE_LISTEN="0.0.0.0",
            NIXCACHE_INDEX_TTL="60",
            NIXCACHE_UPSTREAM="https://a https://b",
            GH_TOKEN="ghp_other",
        )
        self.assertEqual(values["REPO"], "acme/cache")
        self.assertEqual(values["REGISTRY"], "reg.example")
        self.assertEqual(values["PORT"], 5000)
        self.assertEqual(values["LISTEN_ADDR"], "0.0.0.0")
        self.assertEqual(values["INDEX_TTL"], 60)
        self.assertEqual(values["UPSTREAM_CACHES"], ["https://a", "https://b"])
        self.assertEqual(values["GITHUB_TOKEN"], "ghp_other")
        self.assertEqual(values["INDEX_DIR"], "/home/testuser/.cache/nixcache-proxy/acme--cache")

    def test_index_dir_precedence(self):
        self.assertEqual(
            config_snapshot(NIXCACHE_INDEX_DIR="/x", CACHE_DIRECTORY="/y")["INDEX_DIR"],
            "/x",
        )
        self.assertEqual(config_snapshot(CACHE_DIRECTORY="/y")["INDEX_DIR"], "/y")

    def test_token_precedence(self):
        self.assertEqual(
            config_snapshot(GITHUB_TOKEN="ghp_main", GH_TOKEN="ghp_other")["GITHUB_TOKEN"],
            "ghp_main",
        )
        self.assertEqual(config_snapshot(GITHUB_TOKEN="", GH_TOKEN="ghp_other")["GITHUB_TOKEN"], "ghp_other")


class FetchHelpers(unittest.TestCase):
    def test_fetch_url_returns_none_on_network_error(self):
        with mock.patch.object(
            config.urllib.request,
            "urlopen",
            side_effect=urllib.error.URLError("offline"),
        ):
            self.assertIsNone(config.fetch_url("https://example.invalid/narinfo"))

    def test_open_stream_returns_none_tuple_on_http_error(self):
        error = urllib.error.HTTPError("https://example.invalid", 404, "missing", {}, None)
        with mock.patch.object(config.urllib.request, "urlopen", side_effect=error):
            self.assertEqual(config.open_stream("https://example.invalid/nar/abc.nar.xz"), (None, 0))

    def test_headers_are_forwarded(self):
        with mock.patch.object(config.urllib.request, "urlopen", return_value=mock.MagicMock()) as urlopen:
            config.fetch_url("https://example.invalid", {"Authorization": "Bearer tok"})
            request = urlopen.call_args.args[0]
            self.assertEqual(request.get_header("Authorization"), "Bearer tok")


class CacheIndexMapping(unittest.TestCase):
    def test_nar_map_and_lookup_without_network(self):
        cache_index = proxy_index.CacheIndex()
        cache_index._index = {
            "entries": {
                "abc": {
                    "narinfo": "StorePath: /nix/store/aaa-abc\nURL: nar/abc.nar.xz\n",
                    "nar_digest": "sha256:aaa",
                },
                "def": {"narinfo": "StorePath: /nix/store/bbb-def\n"},
            },
            "gc_roots": [],
            "public_key": "key:pub",
        }
        # Avoid the TTL-triggered refresh: this test exercises pure lookup logic.
        cache_index._last_fetch = time.time()
        cache_index._rebuild_nar_map()

        self.assertEqual(cache_index.find_nar_digest("abc.nar.xz"), "sha256:aaa")
        self.assertIsNone(cache_index.find_nar_digest("missing.nar.xz"))
        self.assertEqual(cache_index.lookup("abc")["nar_digest"], "sha256:aaa")
        self.assertIsNone(cache_index.lookup("missing"))

    def test_empty_index_is_safe(self):
        cache_index = proxy_index.CacheIndex()
        cache_index._last_fetch = time.time()  # no TTL refresh / network
        self.assertEqual(cache_index.get(), {"entries": {}, "gc_roots": []})


class ServerInfo(unittest.TestCase):
    def test_nix_cache_info(self):
        body = server.get_nci_response()
        self.assertTrue(body.endswith(b"\n"))
        for line in (b"StoreDir: /nix/store", b"WantMassQuery: 1", b"Priority: 40"):
            self.assertIn(line, body)


def run_narinfo(info, *, keyed=False):
    prefix = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    store_path = f"/nix/store/{prefix}-example-1.0"
    payload = {store_path: info} if keyed else [info]
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(
            [
                sys.executable,
                str(CACHE_LIB / "narinfo.py"),
                store_path,
                prefix,
                str(Path(tmp) / "nar" / f"{prefix}.nar.xz"),
                "123",
                "filehash",
                tmp,
                json.dumps(payload),
            ],
            capture_output=True,
            text=True,
            check=True,
        )
        return (Path(tmp) / f"{prefix}.narinfo").read_text()


class NarinfoScript(unittest.TestCase):
    INFO = {
        "narHash": "sha256-narhash",
        "narSize": 42,
        "references": [
            "/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-dep-2",
            "/nix/store/cccccccccccccccccccccccccccccccc-other",
        ],
        "deriver": "/nix/store/dddddddddddddddddddddddddddddddd-drv",
        "signatures": ["rodrig20-nixdots:abc"],
    }

    def test_writes_full_narinfo(self):
        text = run_narinfo(self.INFO)
        for line in (
            "StorePath: /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-example-1.0",
            "URL: nar/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.nar.xz",
            "FileHash: sha256:filehash",
            "FileSize: 123",
            "NarHash: sha256-narhash",
            "NarSize: 42",
            "References: bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-dep-2 cccccccccccccccccccccccccccccccc-other",
            "Deriver: dddddddddddddddddddddddddddddddd-drv",
            "Sig: rodrig20-nixdots:abc",
        ):
            self.assertIn(line, text)

    def test_accepts_path_keyed_info(self):
        self.assertEqual(run_narinfo(self.INFO, keyed=True), run_narinfo(self.INFO))

    def test_omits_optional_lines(self):
        text = run_narinfo({"narHash": "h", "narSize": 1})
        for prefix in ("References:", "Deriver:", "Sig:"):
            self.assertNotIn(prefix, text)

    def test_sigs_fallback(self):
        self.assertIn("Sig: key:old", run_narinfo({"sigs": ["key:old"]}))


def run_merge_index(existing, roots, receipts, *, public_key="key:pub"):
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp)
        (path / "existing.json").write_text(existing)
        (path / "roots.json").write_text(json.dumps(roots))
        lines = []
        for receipt in receipts:
            narinfo_file = path / f"{receipt['hash']}.narinfo"
            narinfo_file.write_text(
                f"StorePath: {receipt['store_path']}\nURL: nar/{receipt['hash']}.nar.xz\n"
            )
            lines.append(
                json.dumps(
                    {
                        "hash": receipt["hash"],
                        "narinfo_file": str(narinfo_file),
                        "nar_digest": receipt["nar_digest"],
                        "nar_size": receipt["size"],
                    }
                )
            )
        receipts_file = path / "receipts.jsonl"
        receipts_file.write_text("\n".join(lines) + "\n")
        output = path / "out.json"
        env = clean_env(
            EXISTING_INDEX_FILE=str(path / "existing.json"),
            GC_ROOTS_FILE=str(path / "roots.json"),
            RECEIPTS_FILE=str(receipts_file),
            OUTPUT_FILE=str(output),
            GENERATED_AT="2026-01-01T00:00:00Z",
            NIXCACHE_REPO="rodrig20/nixdots",
            NIXCACHE_REGISTRY="ghcr.io",
            NIXCACHE_IMAGE="ghcr.io/rodrig20/nixdots/nix-cache",
            PUBLIC_KEY=public_key,
        )
        subprocess.run(
            [sys.executable, str(CACHE_LIB / "merge-index.py")],
            env=env,
            capture_output=True,
            text=True,
            check=True,
        )
        return json.loads(output.read_text())


RECEIPTS = [
    {
        "hash": "a" * 32,
        "store_path": f"/nix/store/{'a' * 32}-example-1.0",
        "nar_digest": "sha256:aaa",
        "size": 10,
    },
    {
        "hash": "b" * 32,
        "store_path": f"/nix/store/{'b' * 32}-dep-2",
        "nar_digest": "sha256:bbb",
        "size": 20,
    },
]


class MergeIndexScript(unittest.TestCase):
    def test_builds_index_from_receipts(self):
        index = run_merge_index("not json", ["root-b", "root-a"], RECEIPTS)
        self.assertEqual(index["version"], 1)
        self.assertEqual(index["repo"], "rodrig20/nixdots")
        self.assertEqual(index["registry"], "ghcr.io")
        self.assertEqual(index["image"], "ghcr.io/rodrig20/nixdots/nix-cache")
        self.assertEqual(index["generated"], "2026-01-01T00:00:00Z")
        self.assertEqual(index["public_key"], "key:pub")
        self.assertEqual(set(index["entries"]), {"a" * 32, "b" * 32})
        self.assertEqual(index["entries"]["a" * 32]["name"], "example-1.0")
        self.assertEqual(index["entries"]["b" * 32]["nar_size"], 20)
        self.assertEqual(index["gc_roots"], ["root-a", "root-b"])

    def test_preserves_existing_entries_and_key(self):
        existing = json.dumps(
            {
                "public_key": "key:old",
                "entries": {"old": {"name": "old"}},
                "gc_roots": ["root-old"],
            }
        )
        index = run_merge_index(existing, ["root-new"], RECEIPTS[:1], public_key="")
        self.assertEqual(index["public_key"], "key:old")
        self.assertEqual(set(index["entries"]), {"old", "a" * 32})
        self.assertEqual(index["gc_roots"], ["root-new", "root-old"])


class ShellHelpers(unittest.TestCase):
    def test_substituter_block_is_idempotent(self):
        result = run_bash(
            r"""
set -euo pipefail
source lib/cache/substituter.sh
conf=$(mktemp)
printf 'experimental-features = nix-command flakes' > "$conf"
self_substituter_configure "$conf" 'key:pub'
self_substituter_configure "$conf" 'key:pub'
echo "MARKERS=$(grep -c '^# >>> nixcache self-substituter >>>$' "$conf")"
echo "SUBS=$(grep -c '^extra-substituters = http://127.0.0.1:37515$' "$conf")"
echo "KEYS=$(grep -c '^extra-trusted-public-keys = key:pub$' "$conf")"
echo "ORIGINAL=$(grep -c '^experimental-features = nix-command flakes$' "$conf")"
echo "FIRST=$(head -1 "$conf")"
self_substituter_strip "$conf"
echo "AFTER=$(grep -c 'nixcache self-substituter' "$conf" || true)"
echo "KEPT=$(grep -c '^experimental-features' "$conf")"
rm -f "$conf"
"""
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        values = parse_pairs(result)
        self.assertEqual(values["MARKERS"], "1")
        self.assertEqual(values["SUBS"], "1")
        self.assertEqual(values["KEYS"], "1")
        self.assertEqual(values["ORIGINAL"], "1")
        self.assertEqual(values["FIRST"], "experimental-features = nix-command flakes")
        self.assertEqual(values["AFTER"], "0")
        self.assertEqual(values["KEPT"], "1")

    def test_substituter_without_public_key(self):
        result = run_bash(
            r"""
set -euo pipefail
source lib/cache/substituter.sh
conf=$(mktemp)
: > "$conf"
self_substituter_configure "$conf" ''
echo "KEYS=$(grep -c '^extra-trusted-public-keys' "$conf" || true)"
rm -f "$conf"
"""
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(parse_pairs(result)["KEYS"], "0")

    def test_oci_token_refreshes_after_240s(self):
        result = run_bash(
            r"""
set -euo pipefail
source lib/cache/oci.sh
err() { :; }
NIXCACHE_REPO=rodrig20/nixdots
NIXCACHE_REGISTRY=ghcr.io
GITHUB_TOKEN=test-token
FAKE_NOW=1000
date() { echo "$FAKE_NOW"; }
CALLS=$(mktemp)
: > "$CALLS"
curl() { echo x >> "$CALLS"; printf '{"token":"tok-%s"}' "$(wc -l < "$CALLS")"; }
oci_token=""
oci_token_time=0
oci_get_token; T1="$oci_token"; C1=$(wc -l < "$CALLS")
FAKE_NOW=1100
oci_get_token; T2="$oci_token"; C2=$(wc -l < "$CALLS")
FAKE_NOW=1300
oci_get_token; T3="$oci_token"; C3=$(wc -l < "$CALLS")
echo "TOKENS=$T1,$T2,$T3"
echo "CALLS=$C1,$C2,$C3"
rm -f "$CALLS"
"""
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        values = parse_pairs(result)
        self.assertEqual(values["TOKENS"], "tok-1,tok-1,tok-2")
        self.assertEqual(values["CALLS"], "1,1,2")


if __name__ == "__main__":
    unittest.main()
