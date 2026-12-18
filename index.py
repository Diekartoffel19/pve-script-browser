"""Read public script headers as data. Never unpack or execute the archive."""
import json
import re
import sys
import tarfile
import urllib.request
from pathlib import Path


SOURCE = "https://codeload.github.com/community-scripts/ProxmoxVE/tar.gz/refs/heads/main"
PATH = re.compile(r"[^/]+/(ct|vm|turnkey|tools/pve|tools/addon)/([a-z0-9][a-z0-9_.-]*)\.sh")
DEFAULT = re.compile(r'^(var_\w+)="\$\{\1:-([^}"$]+)\}"', re.M)


def describe(match, text):
    folder, slug = match.groups()
    kind = folder.split("/")[-1]
    values = dict(DEFAULT.findall(text))
    title = re.search(r'^APP="([^"$`]+)"', text, re.M)
    name = title[1] if title else slug.replace("-", " ").title()
    resources = {"os": values.get("var_os", ""), "version": values.get("var_version", "")}
    for key, var in (("cpu", "var_cpu"), ("ram", "var_ram"), ("hdd", "var_disk")):
        raw = values.get(var, "")
        resources[key] = int(raw) if raw.isdecimal() else 0
    return {
        "type": kind, "slug": slug, "name": name,
        "path": f"{folder}/{slug}.sh", "resources": resources,
        "tags": values.get("var_tags", "").split(";"),
        "privileged": values.get("var_unprivileged") == "0",
        "arm64": values.get("var_arm64") == "yes",
        "updateable": "update_script()" in text,
    }


def read_index(stream):
    items = []
    with tarfile.open(fileobj=stream, mode="r|gz") as archive:
        for entry in archive:
            match = PATH.fullmatch(entry.name)
            if match and entry.isfile():
                header = archive.extractfile(entry).read(65536).decode("utf-8", "replace")
                items.append(describe(match, header))
    if len(items) < 700 or {item["type"] for item in items} != {"ct", "vm", "pve", "addon", "turnkey"}:
        raise ValueError("Incomplete script archive")
    return items


if __name__ == "__main__":
    source = open(sys.argv[1], "rb") if len(sys.argv) > 1 else urllib.request.urlopen(SOURCE, timeout=45)
    with source:
        json.dump(read_index(source), sys.stdout, ensure_ascii=True, separators=(",", ":"))
