#!/usr/bin/env bash
set -Eeuo pipefail

installer_url=https://raw.githubusercontent.com/Diekartoffel19/pve-script-browser/v0.3.0/install.sh
template_storage=${TEMPLATE_STORAGE:-local}
bridge=${BRIDGE:-vmbr0}
hostname=${LXC_HOSTNAME:-pve-skriptregal}
net=${LXC_NET:-name=eth0,bridge=$bridge,ip=dhcp}

if (( EUID != 0 )) || ! command -v pveversion >/dev/null; then
  echo 'Dieses Skript als root in der Shell des Proxmox-Hosts ausführen.' >&2
  exit 1
fi

ctid=${CTID:-$(pvesh get /cluster/nextid)}
root_storage=${ROOT_STORAGE:-$(pvesm status --content rootdir | awk '$3 == "active" && !found {print $1; found=1}')}
if [[ -z "$root_storage" ]]; then
  echo 'Kein aktiver LXC-Speicher gefunden. ROOT_STORAGE angeben.' >&2
  exit 1
fi

template=$(pveam list "$template_storage" | awk '$1 ~ /\/debian-(12|13)-standard_.*_amd64\.tar\.(zst|gz)$/ { print $1 }' | sort -V | tail -n 1)
if [[ -z "$template" ]]; then
  pveam update
  template_file=$(pveam available --section system | awk '$2 ~ /^debian-(12|13)-standard_.*_amd64\.tar\.(zst|gz)$/ { print $2 }' | sort -V | tail -n 1)
  if [[ -z "$template_file" ]]; then
    echo 'Im Proxmox-Katalog fehlt eine Debian-12/13-Vorlage für amd64.' >&2
    exit 1
  fi
  pveam download "$template_storage" "$template_file"
  template="$template_storage:vztmpl/$template_file"
fi

installer=$(mktemp)
trap 'rm -f -- "$installer"' EXIT
curl -fLSs --retry 3 --connect-timeout 15 --max-time 90 "$installer_url" -o "$installer"

printf 'Erstelle LXC %s auf %s mit Netzwerk %s.\n' "$ctid" "$root_storage" "$net"
pct create "$ctid" "$template" --hostname "$hostname" --unprivileged 1 \
  --rootfs "$root_storage:4" --cores 1 --memory 512 --swap 128 --net0 "$net" --onboot 1
trap 'printf "Installation unterbrochen. Container %s ist vorhanden. Die Installation kann in seiner Konsole fortgesetzt werden.\n" "$ctid" >&2' ERR
pct start "$ctid"

for attempt in {1..45}; do
  if pct exec "$ctid" -- getent ahostsv4 deb.debian.org >/dev/null 2>&1; then
    break
  fi
  if (( attempt == 45 )); then
    echo 'Der Container kann deb.debian.org nicht auflösen. Netzwerk und DNS prüfen.' >&2
    exit 1
  fi
  sleep 2
done

pct push "$ctid" "$installer" /tmp/pve-script-browser-install.sh
pct exec "$ctid" -- bash /tmp/pve-script-browser-install.sh
pct exec "$ctid" -- rm -f /tmp/pve-script-browser-install.sh
printf 'Container-ID: %s\n' "$ctid"
