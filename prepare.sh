#!/usr/bin/env bash
set -eu
python3 - <<'PY'
from pathlib import Path

def replace(file, before, after):
    path = Path(file)
    text = path.read_text()
    if after in text:
        return
    if text.count(before) != 1:
        raise SystemExit(f"Unexpected PVE Scripts Local version in {file}")
    path.write_text(text.replace(before, after))

replace("src/app/_components/ScriptsGrid.tsx",
        "return name.includes(query) ?? slug.includes(query);",
        "return name.includes(query) || slug.includes(query);")
replace("src/server/services/scriptDownloader.js",
        "return `tools/addon/${slug}.sh`;",
        "return `tools/addon/${slug.replace(/^addon--/, '')}.sh`;")
PY
