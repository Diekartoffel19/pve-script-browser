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
  if pct exec "$id" -- test -f /opt/ProxmoxVE-Local/src/server/ssh-service.js 2>/dev/null; then
    matches+=("$id")
  fi
done <<< "$containers"

if (( ${#matches[@]} == 0 )); then
  echo 'Kein laufender PVE-Scripts-Local-Container auf diesem Host gefunden.' >&2
  exit 1
fi
if (( ${#matches[@]} > 1 )); then
  printf 'Mehrere Installationen gefunden (%s). Mit CTID=<ID> vor bash erneut ausführen.\n' "${matches[*]}" >&2
  exit 1
fi
id=${matches[0]}
printf 'Prüfe SSH-Werkzeuge in Container %s …\n' "$id"
pct exec "$id" -- bash -ec '
  export DEBIAN_FRONTEND=noninteractive
  if ! (command -v ssh && command -v sshpass && command -v expect && command -v rsync) >/dev/null; then
    apt-get -o Acquire::Retries=3 update
    apt-get -o Acquire::Retries=3 install -y --no-install-recommends openssh-client sshpass expect rsync
  fi
  for tool in ssh sshpass expect rsync; do
    command -v "$tool" || exit 1
  done
  systemctl is-active --quiet pvescriptslocal.service || systemctl start pvescriptslocal.service
'
echo 'SSH-Werkzeuge installiert. In der Serververwaltung die Verbindung erneut testen.'
