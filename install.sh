#!/usr/bin/env bash
set -Eeuo pipefail

release=v0.3.0
repository=https://github.com/Diekartoffel19/pve-script-browser
app_dir=/opt/pve-script-browser
unit=pve-script-browser.service

if (( EUID != 0 )) || [[ ! -d /run/systemd/system ]]; then
  echo 'Dieses Skript als root in einem gestarteten Debian-LXC mit systemd ausführen.' >&2
  exit 1
fi
if command -v pveversion >/dev/null; then
  echo 'Auf dem Proxmox-Host stattdessen install-proxmox.sh ausführen.' >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive
apt-get -o Acquire::Retries=3 update
apt-get -o Acquire::Retries=3 install -y --no-install-recommends ca-certificates curl openssh-client openssl python3

install -d -m 0755 "$app_dir/releases"
exec 9>"$app_dir/.install.lock"
flock 9
stage=$(mktemp -d "$app_dir/.install.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
curl -fLSs --retry 3 --connect-timeout 15 --max-time 120 "$repository/archive/refs/tags/$release.tar.gz" -o "$stage/release.tar.gz"
mkdir "$stage/app"
tar -xzf "$stage/release.tar.gz" --strip-components=1 -C "$stage/app"
python3 -m py_compile "$stage/app/app.py" "$stage/app/ssh_install.py" "$stage/app/hosts.py"

if ! id pve-script-browser >/dev/null 2>&1; then
  useradd --system --user-group --no-create-home --shell /usr/sbin/nologin pve-script-browser
fi

directory=/etc/pve-script-browser/ssh
install -d -o root -g pve-script-browser -m 0750 "$directory"
if [[ ! -f "$directory/id_ed25519" ]]; then
  ssh-keygen -q -t ed25519 -N '' -C 'pve-script-browser' -f "$stage/ssh"
  install -o pve-script-browser -g pve-script-browser -m 0600 "$stage/ssh" "$directory/id_ed25519"
fi
address=$(ip -o -4 address show scope global | awk 'NR==1 {split($4, address, "/"); print address[1]}')
if [[ ! -f "$directory/tls.key" || ! -f "$directory/tls.crt" ]]; then
  san=IP:127.0.0.1
  if [[ -n "$address" ]]; then san+=",IP:$address"; fi
  openssl req -x509 -newkey rsa:3072 -sha256 -noenc -days 365 -subj '/CN=PVE Skriptregal' \
    -addext "subjectAltName=$san" -keyout "$stage/tls.key" -out "$stage/tls.crt" 2>"$stage/tls.log" || {
      cat "$stage/tls.log" >&2
      exit 1
    }
  install -o root -g pve-script-browser -m 0640 "$stage/tls.key" "$stage/tls.crt" "$directory"
fi
token=
if [[ ! -f "$directory/config.json" || "${RESET_WEB_KEY:-0}" == 1 ]]; then
  token=$(openssl rand -hex 32)
  digest=$(printf '%s' "$token" | sha256sum | awk '{print $1}')
  python3 - "$directory/config.json" "$digest" > "$stage/config.json" <<'PY'
import json
import sys
from pathlib import Path

path = Path(sys.argv[1])
config = json.loads(path.read_text()) if path.exists() else {}
config["token_sha256"] = sys.argv[2]
print(json.dumps(config))
PY
  install -o root -g pve-script-browser -m 0640 "$stage/config.json" "$directory/config.json.new"
  mv -f -- "$directory/config.json.new" "$directory/config.json"
fi

release_dir="$app_dir/releases/$release"
if [[ ! -d "$release_dir" ]]; then
  chmod 0755 "$stage/app"
  mv -- "$stage/app" "$release_dir"
fi
install -m 0644 "$release_dir/$unit" "/etc/systemd/system/$unit"
ln -s -- "$release_dir" "$stage/current"
mv -Tf -- "$stage/current" "$app_dir/current"
systemctl daemon-reload
systemctl enable "$unit"
systemctl restart "$unit"

port=8787
if [[ -r /etc/default/pve-script-browser ]]; then
  # The administrator may override both values in the systemd environment file.
  printf 'Dienst gestartet. Adresse und Port stehen in /etc/default/pve-script-browser.\n'
else
  for attempt in {1..15}; do
    if curl -fsS --cacert "$directory/tls.crt" --max-time 2 "https://127.0.0.1:$port/" >/dev/null; then
      break
    fi
    if (( attempt == 15 )); then
      journalctl -u "$unit" -n 20 --no-pager >&2
      exit 1
    fi
    sleep 1
  done
  printf 'PVE Skriptregal läuft auf https://%s:%s\n' "${address:-CONTAINER-IP}" "$port"
fi
systemctl is-active --quiet "$unit"
if [[ -n "$token" ]]; then
  printf 'Installationsschlüssel: %s\n' "$token"
fi
openssl x509 -in "$directory/tls.crt" -noout -fingerprint -sha256
