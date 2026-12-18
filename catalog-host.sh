#!/usr/bin/env bash
set -Eeuo pipefail
if (( EUID != 0 )) || ! command -v pct >/dev/null; then
  echo 'Als root auf dem Proxmox-Host ausführen.' >&2
  exit 1
fi
containers=$(pct list)
matches=()
while read -r id state _; do
  [[ "$id" =~ ^[0-9]+$ && "$state" == running ]] || continue
  [[ -z "${CTID:-}" || "$id" == "$CTID" ]] || continue
  if pct exec "$id" -- test -f /opt/ProxmoxVE-Local/src/server/services/pbScripts.ts 2>/dev/null; then
    matches+=("$id")
  fi
done <<< "$containers"
if (( ${#matches[@]} == 0 )); then
  echo 'Kein laufender PVE-Scripts-Local-Container gefunden.' >&2
  exit 1
elif (( ${#matches[@]} > 1 )); then
  printf 'Mehrere Installationen (%s). Mit CTID=<ID> vor bash erneut ausführen.\n' "${matches[*]}" >&2
  exit 1
fi
setup=$(curl -fsSL --retry 3 https://raw.githubusercontent.com/Diekartoffel19/pve-script-browser/v1.1.0/setup-catalog.sh)
printf 'Richte den Katalog in LXC %s ein …\n' "${matches[0]}"
pct exec "${matches[0]}" -- bash -c "$setup"
echo 'Katalog eingerichtet. Browserseite neu laden.'
