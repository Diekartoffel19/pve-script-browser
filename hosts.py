import hashlib
import ipaddress
import json
import re
import secrets
import subprocess
import threading
from pathlib import Path


NODE = re.compile(r"[A-Za-z0-9][A-Za-z0-9.-]{0,62}")
KEY = re.compile(r"ssh-ed25519 (AAAAC3NzaC1lZDI1NTE5AAAAI[A-Za-z0-9+/]{43})")
TASK = re.compile(r"UPID:[A-Za-z0-9:._@!+-]{10,400}")


class HostError(Exception):
    pass


class Hosts:
    def __init__(self, directory, state, config):
        self.directory = Path(directory)
        self.state = state
        self.file = self.state / "hosts.json"
        self.lock = threading.Lock()
        self.public_key = " ".join(subprocess.check_output(
            ["/usr/bin/ssh-keygen", "-y", "-f", str(self.directory / "id_ed25519")], text=True, timeout=5,
        ).split()[:2])
        try:
            self.records = json.loads(self.file.read_text(encoding="utf-8"))
        except FileNotFoundError:
            self.records = {}
            legacy = config.get("host")
            if legacy and (directory / "known_hosts").is_file():
                _, kind, key = (directory / "known_hosts").read_text(encoding="utf-8").split()[:3]
                record = self.validate({"name": legacy, "host": legacy, "port": 22, "key": f"{kind} {key}"})
                self.write_key(record)
                self.persist({record["id"]: record})

    def validate(self, data):
        name = data["name"].strip()
        host = str(ipaddress.IPv4Address(data["host"]))
        port = data["port"]
        key = " ".join(data["key"].split()[:2])
        if not 0 < len(name) <= 80 or type(port) is not int or not 0 < port < 65536 or not KEY.fullmatch(key):
            raise ValueError("Name, SSH-Port oder öffentlicher Hostschlüssel ist ungültig.")
        return {"id": secrets.token_hex(12), "name": name, "host": host, "port": port, "key": key}

    def pin_path(self, record):
        endpoint = f"{record['host']}:{record['port']}:{record['key']}"
        digest = hashlib.sha256(endpoint.encode()).hexdigest()
        return self.state / f"known-{digest}"

    def write_key(self, record):
        host, port = record["host"], record["port"]
        endpoint = host if port == 22 else f"[{host}]:{port}"
        pin = self.pin_path(record)
        staging = pin.with_suffix("." + secrets.token_hex(8))
        staging.write_text(f"{endpoint} {record['key']}\n", encoding="ascii")
        staging.replace(pin)

    def persist(self, records):
        staging = self.file.with_suffix(".tmp")
        staging.write_text(json.dumps(records), encoding="utf-8")
        staging.replace(self.file)
        self.records = records

    def list(self):
        with self.lock:
            return list(self.records.values())

    def get(self, host_id):
        with self.lock:
            record = self.records.get(host_id)
            if not record:
                raise HostError("Wähle zuerst einen gespeicherten Proxmox-Server.")
            return record

    def save(self, body):
        record = self.validate(body)
        self.write_key(record)
        inventory = self.inventory(record)
        with self.lock:
            previous = body.get("id")
            if previous and previous not in self.records:
                raise HostError("Der Server wurde zwischenzeitlich entfernt.")
            same = next((item for item in self.records.values()
                         if (item["host"], item["port"]) == (record["host"], record["port"])), None)
            if same and previous != same["id"]:
                raise HostError("Dieser Server ist schon gespeichert.")
            record["id"] = previous or record["id"]
            self.persist({**self.records, record["id"]: record})
        return {"server": record, "inventory": inventory}

    def remove(self, host_id):
        with self.lock:
            if host_id not in self.records:
                raise HostError("Server nicht gefunden.")
            self.persist({key: value for key, value in self.records.items() if key != host_id})

    def command(self, record, remote, interactive=False):
        return [
            "/usr/bin/ssh", "-tt" if interactive else "-T", "-F", "/dev/null", "-e", "none",
            "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes",
            "-o", "StrictHostKeyChecking=yes", "-o", "UpdateHostKeys=no",
            "-o", f"UserKnownHostsFile={self.pin_path(record)}",
            "-o", "GlobalKnownHostsFile=/dev/null", "-o", "HostKeyAlgorithms=ssh-ed25519",
            "-o", "ClearAllForwardings=yes", "-o", "ForwardAgent=no",
            "-o", "ConnectTimeout=6", "-o", "ServerAliveInterval=10", "-o", "ServerAliveCountMax=2",
            "-i", str(self.directory / "id_ed25519"), "-p", str(record["port"]),
            f"root@{record['host']}", remote,
        ]

    def query(self, record, operation):
        try:
            result = subprocess.run(
                self.command(record, f"pve-script-browser {operation}"),
                capture_output=True, text=True, timeout=20, stdin=subprocess.DEVNULL, check=True,
            )
            return json.loads(result.stdout)
        except subprocess.TimeoutExpired:
            raise HostError("Der Proxmox-Server antwortet nicht rechtzeitig.") from None
        except subprocess.CalledProcessError as error:
            message = error.stderr.splitlines()
            detail = message[-1][:240] if message else "Prüfe die Host-Kopplung und die SSH-Verbindung."
            raise HostError(detail) from None
        except (ValueError, OSError):
            raise HostError("Der Host lieferte keine lesbare Antwort. Prüfe die Host-Kopplung.") from None

    def inventory(self, record):
        data = self.query(record, "inventory")
        if not isinstance(data, dict) or not isinstance(data.get("resources"), list):
            raise HostError("Der Host lieferte keine Proxmox-Übersicht.")
        return data

    def power(self, record, body):
        node, kind, vmid, action = (body[field] for field in ("node", "kind", "vmid", "action"))
        if not NODE.fullmatch(node) or kind not in {"qemu", "lxc"} or type(vmid) is not int or not 100 <= vmid <= 999999999:
            raise ValueError("Ungültiger Proxmox-Gast.")
        if action not in {"start", "shutdown", "reboot"}:
            raise ValueError("Unbekannte Gastaktion.")
        task = self.query(record, f"power {node} {kind} {vmid} {action}")
        if not isinstance(task, str) or not TASK.fullmatch(task):
            raise HostError("Proxmox hat keine Aufgaben-ID zurückgegeben. Aktualisiere die Übersicht.")
        return {"task": task}

    def task(self, record, body):
        node, task = body["node"], body["task"]
        if not NODE.fullmatch(node) or not TASK.fullmatch(task):
            raise ValueError("Ungültige Proxmox-Aufgabe.")
        data = self.query(record, f"task {node} {task}")
        if not isinstance(data, dict) or data.get("status") not in {"running", "stopped"}:
            raise HostError("Proxmox meldet keinen Aufgabenstatus.")
        return {"status": data["status"], "exit": data.get("exitstatus")}
