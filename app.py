import argparse
import json
import logging
import os
import re
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


REPOSITORY = "community-scripts/ProxmoxVE"
API_URL = f"https://api.github.com/repos/{REPOSITORY}"
PATH_PATTERN = re.compile(r"(ct|vm|turnkey|tools/pve)/([a-z0-9][a-z0-9._-]*)\.sh")
REVISION_PATTERN = re.compile(r"[a-f0-9]{40}")
CACHE_SECONDS = 3600
STATIC = Path(__file__).resolve().parent / "static"
ASSETS = {
    "/": ("index.html", "text/html; charset=utf-8"),
    "/style.css": ("style.css", "text/css; charset=utf-8"),
    "/app.js": ("app.js", "text/javascript; charset=utf-8"),
}


def github_json(path):
    request = urllib.request.Request(
        API_URL + path, headers={"Accept": "application/vnd.github+json", "User-Agent": "PVE-Skriptregal"}
    )
    with urllib.request.urlopen(request, timeout=12) as response:
        body = response.read(8 * 1024 * 1024 + 1)
    if len(body) > 8 * 1024 * 1024:
        raise ValueError("GitHub-Antwort ist zu groß")
    return json.loads(body)


def build_catalog(tree, revision):
    if tree.get("truncated"):
        raise ValueError("Unvollständiger GitHub-Katalog")
    scripts = []
    for entry in tree["tree"]:
        path = entry["path"]
        match = PATH_PATTERN.fullmatch(path)
        if not match or entry["type"] != "blob" or entry["mode"] not in {"100644", "100755"}:
            continue
        category, name = match.groups()
        scripts.append({"path": path, "category": category, "name": name})
    if not scripts:
        raise ValueError("GitHub-Katalog enthält keine Skripte")
    return {
        "revision": revision,
        "updated": int(time.time()),
        "scripts": sorted(scripts, key=lambda script: (script["name"], script["path"])),
    }


class Catalog:
    def __init__(self, cache_path):
        self.cache_path = cache_path
        self.lock = threading.Lock()
        self.retry_after = 0
        try:
            self.data = json.loads(cache_path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            self.data = None

    def get(self):
        with self.lock:
            now = time.time()
            if self.data and now - self.data["updated"] < CACHE_SECONDS:
                return {**self.data, "stale": False}
            if now >= self.retry_after:
                try:
                    revision = github_json("/git/ref/heads/main")["object"]["sha"]
                    if not REVISION_PATTERN.fullmatch(revision):
                        raise ValueError("Ungültiger GitHub-Commit")
                    self.data = build_catalog(github_json(f"/git/trees/{revision}?recursive=1"), revision)
                except (OSError, ValueError, KeyError, TypeError) as error:
                    logging.warning("Katalog konnte nicht geladen werden: %s", error)
                    self.retry_after = time.time() + 60
                else:
                    try:
                        temp_path = self.cache_path.with_suffix(".tmp")
                        temp_path.write_text(json.dumps(self.data), encoding="utf-8")
                        temp_path.replace(self.cache_path)
                    except OSError as error:
                        logging.warning("Katalog konnte nicht gespeichert werden: %s", error)
                    return {**self.data, "stale": False}
            return {**self.data, "stale": True} if self.data else None


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path == "/api/catalog":
            catalog = self.server.catalog.get()
            if catalog is None:
                self.send_content(503, "application/json", b'{"error":"catalog unavailable"}')
                return
            self.send_content(200, "application/json", json.dumps(catalog).encode())
            return
        if path in ASSETS:
            filename, mime = ASSETS[path]
            self.send_content(200, mime, (STATIC / filename).read_bytes())
            return
        self.send_content(404, "text/plain; charset=utf-8", b"Seite nicht gefunden")

    def send_content(self, status, mime, body):
        self.send_response(status)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header(
            "Content-Security-Policy",
            "default-src 'self'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'",
        )
        self.end_headers()
        self.wfile.write(body)


def main():
    parser = argparse.ArgumentParser(description="PVE Skriptregal")
    parser.add_argument("--bind", default=os.environ.get("PVE_SCRIPT_BIND", "127.0.0.1"))
    parser.add_argument("--port", type=int, default=os.environ.get("PVE_SCRIPT_PORT", "8787"))
    parser.add_argument("--state", type=Path, default=os.environ.get("STATE_DIRECTORY", "."))
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO)
    with ThreadingHTTPServer((args.bind, args.port), Handler) as server:
        server.catalog = Catalog(args.state / "catalog.json")
        logging.info("PVE Skriptregal lauscht auf %s:%d", *server.server_address)
        server.serve_forever()


if __name__ == "__main__":
    main()
