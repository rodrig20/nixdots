"""Cache-index: store hash -> narinfo + NAR blob digest, mirrored to disk."""
import json
import sys
import threading
import time

from config import INDEX_DIR, INDEX_TTL
from ghcr import ghcr_fetch, ghcr_fetch_blob

# ── Index ─────────────────────────────────────────────────────────────

class CacheIndex:
    def __init__(self):
        self._index: dict | None = None
        self._nar_map: dict[str, str] = {}
        self._lock = threading.Lock()
        self._last_fetch = 0.0
        self._index_file = INDEX_DIR / "cache-index.json"

    def _refresh_if_stale(self):
        """Reload the index when the TTL expires. Caller holds the lock."""
        if time.time() - self._last_fetch > INDEX_TTL:
            self._refresh()

    def get(self) -> dict:
        with self._lock:
            self._refresh_if_stale()
            return self._index or {"entries": {}, "gc_roots": []}

    def force_refresh(self) -> int:
        with self._lock:
            self._last_fetch = 0.0
            self._refresh()
            entries = self._index.get("entries", {}) if self._index else {}
            return len(entries)

    def _refresh(self):
        manifest_data = ghcr_fetch("/manifests/cache-index")
        if manifest_data:
            try:
                manifest = json.loads(manifest_data)
                layers = manifest.get("layers", [])
                if layers:
                    index_digest = layers[0]["digest"]
                    index_data = ghcr_fetch_blob(index_digest)
                    if index_data:
                        self._index = json.loads(index_data)
                        self._index_file.parent.mkdir(parents=True, exist_ok=True)
                        self._index_file.write_bytes(index_data)
                        print(f"[nixcache-proxy] Index refreshed: "
                              f"{len(self._index.get('entries', {}))} entries",
                              file=sys.stderr)
            except (json.JSONDecodeError, KeyError):
                pass

        if not self._index and self._index_file.exists():
            try:
                self._index = json.loads(self._index_file.read_bytes())
            except json.JSONDecodeError:
                pass

        self._rebuild_nar_map()
        self._last_fetch = time.time()

    def _rebuild_nar_map(self):
        """Index NAR filename -> OCI blob digest for O(1) request lookups."""
        nar_map: dict[str, str] = {}
        for entry in (self._index or {}).get("entries", {}).values():
            narinfo = entry.get("narinfo", "")
            for line in narinfo.splitlines():
                if line.startswith("URL: "):
                    url = line[len("URL: "):].strip()
                    digest = entry.get("nar_digest")
                    if digest:
                        nar_map[url.rsplit("/", 1)[-1]] = digest
                    break
        self._nar_map = nar_map

    def lookup(self, store_hash: str) -> dict | None:
        index = self.get()
        return index.get("entries", {}).get(store_hash)

    def find_nar_digest(self, nar_basename: str) -> str | None:
        """Return the OCI blob digest for a cached NAR, if present."""
        with self._lock:
            self._refresh_if_stale()
            return self._nar_map.get(nar_basename)


cache_index = CacheIndex()
