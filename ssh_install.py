import base64
import hashlib
import hmac
import ipaddress
import json
import os
import re
import secrets
import select
import subprocess
import threading
import time
from pathlib import Path


INSTALL_PATH = re.compile(r"(ct|vm|turnkey)/[a-z0-9][a-z0-9._-]*\.sh")
COMMIT = re.compile(r"[a-f0-9]{40}")
BUFFER_LIMIT = 512 * 1024
IDLE_LIMIT = 30 * 60


class Session:
    def __init__(self, command, path, columns, rows):
        import pty

        self.id = secrets.token_hex(16)
        self.path = path
        self.lock = threading.Lock()
        self.buffer = bytearray()
        self.offset = 0
        self.last_seen = time.monotonic()
        self.exit_code = None
        self.fd, slave = pty.openpty()
        try:
            self.resize(columns, rows)
            self.process = subprocess.Popen(
                command, stdin=slave, stdout=slave, stderr=slave,
                env={**os.environ, "TERM": "xterm-256color"}, start_new_session=True,
            )
        except BaseException:
            os.close(self.fd)
            raise
        finally:
            os.close(slave)
        os.set_blocking(self.fd, False)
        threading.Thread(target=self.read_output, daemon=True).start()

    def resize(self, columns, rows):
        import termios

        termios.tcsetwinsize(self.fd, (rows, columns))

    def read_output(self):
        try:
            while time.monotonic() - self.last_seen < IDLE_LIMIT:
                if not select.select([self.fd], [], [], 1)[0]:
                    if self.process.poll() is not None:
                        break
                    continue
                try:
                    data = os.read(self.fd, 65536)
                except OSError:
                    break
                if not data:
                    break
                with self.lock:
                    self.buffer.extend(data)
                    excess = len(self.buffer) - BUFFER_LIMIT
                    if excess > 0:
                        del self.buffer[:excess]
                        self.offset += excess
        finally:
            with self.lock:
                os.close(self.fd)
                try:
                    self.exit_code = self.process.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    self.process.kill()
                    self.exit_code = self.process.wait()

    def output(self, offset):
        with self.lock:
            self.last_seen = time.monotonic()
            start = max(offset - self.offset, 0)
            return {
                "data": base64.b64encode(self.buffer[start:]).decode("ascii"),
                "offset": self.offset + len(self.buffer),
                "truncated": offset < self.offset,
                "exit": self.exit_code,
            }

    def input(self, data):
        with self.lock:
            return os.write(self.fd, data) if self.exit_code is None else 0

    def set_size(self, columns, rows):
        with self.lock:
            if self.exit_code is None:
                self.resize(columns, rows)


class SSHInstaller:
    def __init__(self, directory):
        self.directory = Path(directory)
        config = json.loads((self.directory / "config.json").read_text(encoding="utf-8"))
        self.host = str(ipaddress.IPv4Address(config["host"]))
        self.password_hash = config["token_sha256"]
        if not re.fullmatch(r"[a-f0-9]{64}", self.password_hash):
            raise ValueError("Ungültige SSH-Konfiguration")
        self.lock = threading.Lock()
        self.session = None

    def authorized(self, header):
        scheme, _, token = (header or "").partition(" ")
        if scheme != "Bearer" or not re.fullmatch(r"[a-f0-9]{64}", token):
            return False
        digest = hashlib.sha256(token.encode("ascii")).hexdigest()
        return hmac.compare_digest(digest, self.password_hash)

    def start(self, revision, path, columns, rows):
        if not COMMIT.fullmatch(revision) or not INSTALL_PATH.fullmatch(path):
            raise ValueError("Ungültiges Installationsskript")
        with self.lock:
            if self.session and self.session.exit_code is None:
                raise RuntimeError("Eine Installation läuft bereits.")
            self.session = Session([
                "/usr/bin/ssh", "-tt", "-F", "/dev/null", "-e", "none",
                "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes",
                "-o", "StrictHostKeyChecking=yes", "-o", "UpdateHostKeys=no",
                "-o", f"UserKnownHostsFile={self.directory / 'known_hosts'}",
                "-o", "GlobalKnownHostsFile=/dev/null",
                "-o", "ClearAllForwardings=yes", "-o", "ForwardAgent=no",
                "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15",
                "-o", "ServerAliveCountMax=3", "-i", str(self.directory / "id_ed25519"),
                f"root@{self.host}", f"pve-script-browser {revision} {path}",
            ], path, columns, rows)
            return self.session
