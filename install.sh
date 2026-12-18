#!/usr/bin/env bash
set -Eeuo pipefail

release=v0.2.0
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
python3 -m py_compile "$stage/app/app.py"
python3 -m py_compile "$stage/app/ssh_install.py"

if ! id pve-script-browser >/dev/null 2>&1; then
  useradd --system --user-group --no-create-home --shell /usr/sbin/nologin pve-script-browser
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
protocol=http
health_options=()
if [[ -f /etc/pve-script-browser/ssh/config.json ]]; then
  protocol=https
  health_options=(--insecure)
fi
if [[ -r /etc/default/pve-script-browser ]]; then
  # The administrator may override both values in the systemd environment file.
  printf 'Dienst gestartet. Adresse und Port stehen in /etc/default/pve-script-browser.\n'
else
  for attempt in {1..15}; do
    if curl -fsS "${health_options[@]}" --max-time 2 "$protocol://127.0.0.1:$port/" >/dev/null; then
      break
    fi
    if (( attempt == 15 )); then
      journalctl -u "$unit" -n 20 --no-pager >&2
      exit 1
    fi
    sleep 1
  done
  read -r address _ <<< "$(hostname -I)"
  printf 'PVE Skriptregal läuft auf %s://%s:%s\n' "$protocol" "${address:-CONTAINER-IP}" "$port"
fi
systemctl is-active --quiet "$unit"
