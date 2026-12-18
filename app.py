import argparse
import base64
import binascii
import json
import logging
import os
import re
import ssl
import sys
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

from hosts import HostError
from ssh_install import SSHInstaller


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
    "/terminal.js": ("terminal.js", "text/javascript; charset=utf-8"),
    "/servers.js": ("servers.js", "text/javascript; charset=utf-8"),
    "/vendor/xterm.js": ("vendor/xterm.js", "text/javascript; charset=utf-8"),
    "/vendor/xterm.css": ("vendor/xterm.css", "text/css; charset=utf-8"),
    "/vendor/addon-fit.js": ("vendor/addon-fit.js", "text/javascript; charset=utf-8"),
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


class AppServer(ThreadingHTTPServer):
    def handle_error(self, request, client_address):
        if not isinstance(sys.exc_info()[1], (ssl.SSLError, ConnectionError)):
            super().handle_error(request, client_address)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def setup(self):
        self.request.settimeout(30)
        super().setup()

    def log_request(self, code="-", size="-"):
        if code == 200 and self.path.startswith(("/api/ssh/session?", "/api/ssh/input", "/api/ssh/resize")):
            return
        super().log_request(code, size)

    def do_GET(self):
        url = urlsplit(self.path)
        path = url.path
        if path == "/api/catalog":
            catalog = self.server.catalog.get()
            if catalog is None:
                self.send_content(503, "application/json", b'{"error":"catalog unavailable"}')
                return
            self.send_json(200, {**catalog, "ssh": self.server.installer is not None})
            return
        if path == "/api/status":
            self.send_json(200, {"secure": self.server.installer is not None})
            return
        if path == "/api/hosts":
            installer = self.get_installer()
            if installer:
                self.send_json(200, {"servers": installer.hosts.list(), "publicKey": installer.hosts.public_key})
            return
        if path == "/api/ssh/session":
            installer = self.get_installer()
            if not installer:
                return
            query = parse_qs(url.query)
            current = installer.session
            if not current or current.id != query.get("id", [""])[0]:
                self.send_json(404, {"error": "Sitzung nicht gefunden."})
                return
            try:
                offset = int(query.get("offset", ["0"])[0])
                if offset < 0:
                    raise ValueError
            except ValueError:
                self.send_json(400, {"error": "Ungültige Terminalposition."})
                return
            self.send_json(200, current.output(offset))
            return
        if path in ASSETS:
            filename, mime = ASSETS[path]
            self.send_content(200, mime, (STATIC / filename).read_bytes())
            return
        self.send_content(404, "text/plain; charset=utf-8", b"Seite nicht gefunden")

    def do_POST(self):
        host_actions = {"/api/hosts/save", "/api/hosts/inventory", "/api/hosts/power", "/api/hosts/task", "/api/hosts/remove"}
        if self.path not in host_actions | {"/api/ssh/session", "/api/ssh/input", "/api/ssh/resize"}:
            self.send_json(404, {"error": "Unbekannter Endpunkt."})
            return
        installer = self.get_installer()
        if not installer:
            return
        try:
            length = int(self.headers.get("Content-Length", 0))
            if self.headers.get_content_type() != "application/json" or not 0 < length <= 16384:
                raise ValueError
            body = json.loads(self.rfile.read(length))
            if not isinstance(body, dict):
                raise ValueError
            if self.path in host_actions:
                self.manage_host(installer.hosts, body)
                return
            if self.path == "/api/ssh/session":
                self.start_install(installer, body)
                return
            current = installer.session
            if not current or current.id != body.get("id"):
                self.send_json(404, {"error": "Sitzung nicht gefunden."})
                return
            if self.path == "/api/ssh/resize":
                current.set_size(*self.terminal_size(body))
                self.send_json(200, {})
                return
            data = base64.b64decode(body["data"], validate=True)
            if not 0 < len(data) <= 4096:
                raise ValueError
            self.send_json(200, {"written": current.input(data)})
        except (ValueError, KeyError, TypeError, AttributeError, binascii.Error):
            self.send_json(400, {"error": "Prüfe die Serverdaten oder die Terminalanfrage."})
        except HostError as error:
            self.send_json(409, {"error": str(error)})
        except BlockingIOError:
            self.send_json(200, {"written": 0})
        except OSError:
            self.send_json(503, {"error": "SSH-Terminal ist nicht verfügbar."})

    def manage_host(self, hosts, body):
        action = self.path.rsplit("/", 1)[1]
        if action == "save":
            self.send_json(200, hosts.save(body))
            return
        if action == "remove":
            hosts.remove(body["id"])
            self.send_json(200, {})
            return
        host = hosts.get(body["id"])
        if action == "inventory":
            result = hosts.inventory(host)
        elif action == "power":
            result = hosts.power(host, body)
        else:
            result = hosts.task(host, body)
        self.send_json(200, result)

    def terminal_size(self, body):
        columns, rows = body["columns"], body["rows"]
        if type(columns) is not int or type(rows) is not int or not (12 <= columns <= 350 and 5 <= rows <= 150):
            raise ValueError
        return columns, rows

    def start_install(self, installer, body):
        catalog = self.server.catalog.get()
        path = body["path"]
        revision = body["revision"]
        if not catalog or revision != catalog["revision"] or not any(item["path"] == path for item in catalog["scripts"]):
            self.send_json(409, {"error": "Der Katalog hat sich geändert. Lade die Seite neu."})
            return
        try:
            current = installer.start(body["server"], revision, path, *self.terminal_size(body))
        except RuntimeError:
            current = installer.session
            self.send_json(409, {"error": "Eine Installation läuft bereits.", "id": current.id, "path": current.path})
            return
        self.send_json(201, {"id": current.id, "host": current.host, "path": current.path})

    def get_installer(self):
        installer = self.server.installer
        if not installer:
            self.send_json(404, {"error": "SSH-Installation ist nicht eingerichtet."})
            return None
        if not installer.authorized(self.headers.get("Authorization")):
            self.send_json(401, {"error": "Der Installationsschlüssel ist ungültig."})
            return None
        return installer

    def send_json(self, status, data):
        self.send_content(status, "application/json; charset=utf-8", json.dumps(data).encode())

    def send_content(self, status, mime, body):
        if status >= 400:
            self.close_connection = True
        self.send_response(status)
        if self.close_connection:
            self.send_header("Connection", "close")
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header(
            "Content-Security-Policy",
            "default-src 'self'; style-src 'self' 'unsafe-inline'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'",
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
    with AppServer((args.bind, args.port), Handler) as server:
        server.catalog = Catalog(args.state / "catalog.json")
        server.installer = None
        ssh_directory = Path(os.environ.get("PVE_SCRIPT_SSH_DIR", "/etc/pve-script-browser/ssh"))
        if (ssh_directory / "config.json").is_file():
            server.installer = SSHInstaller(ssh_directory, args.state)
            tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            tls.minimum_version = ssl.TLSVersion.TLSv1_2
            tls.load_cert_chain(ssh_directory / "tls.crt", ssh_directory / "tls.key")
            server.socket = tls.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
        logging.info("PVE Skriptregal lauscht auf %s:%d (TLS: %s)", *server.server_address, bool(server.installer))
        server.serve_forever()


if __name__ == "__main__":
    main()
