#!/usr/bin/env bash
set -Eeuo pipefail

ctid=${CTID:-}
host=${PVE_HOST:-}
if (( EUID != 0 )) || ! command -v pveversion >/dev/null || [[ ! "$ctid" =~ ^[1-9][0-9]{2,8}$ ]]; then
  echo 'Als root auf dem Proxmox-Host ausführen und CTID sowie PVE_HOST setzen.' >&2
  exit 1
fi
if ! ip -o -4 address show scope global | awk '{split($4, a, "/"); print a[1]}' | grep -Fx -- "$host" >/dev/null; then
  echo 'PVE_HOST muss eine lokale IPv4-Adresse dieses Proxmox-Hosts sein.' >&2
  exit 1
fi
if ! pct exec "$ctid" -- test -f /opt/pve-script-browser/current/ssh_install.py; then
  echo 'Installiere zuerst PVE Skriptregal ab v0.2.0 im laufenden Container.' >&2
  exit 1
fi
ct_ip=$(pct exec "$ctid" -- ip -4 route get "$host" | awk '{for (i=1; i<NF; i++) if ($i=="src" && !done) { print $(i+1); done=1 }}')
if [[ ! "$ct_ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
  echo 'Der Container braucht eine IPv4-Route zum Proxmox-Host.' >&2
  exit 1
fi

stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
host_key=$(awk 'NR==1 {print $1, $2}' /etc/ssh/ssh_host_ed25519_key.pub)
if [[ "$host_key" != ssh-ed25519\ * ]]; then
  echo 'OpenSSH benötigt einen aktiven Ed25519-Hostschlüssel.' >&2
  exit 1
fi
cat > "$stage/host-helper" <<'HOST'
#!/usr/bin/env bash
set -Eeuo pipefail
readonly original=${SSH_ORIGINAL_COMMAND:-}
if [[ "$original" == 'pve-script-browser check' ]]; then
  printf 'PVE-Skriptregal SSH OK\n'
  exit 0
fi
if [[ ! "$original" =~ ^pve-script-browser\ ([a-f0-9]{40})\ ((ct|vm|turnkey)/[a-z0-9][a-z0-9._-]*\.sh)$ ]]; then
  echo 'Dieser Schlüssel ist für Community-Installer eingerichtet.' >&2
  exit 1
fi
revision=${BASH_REMATCH[1]}
path=${BASH_REMATCH[2]}
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
url="https://raw.githubusercontent.com/community-scripts/ProxmoxVE/$revision/$path"
cd /root
curl -fLSs --retry 2 --connect-timeout 15 --max-time 90 "$url" -o "$stage/installer.sh"
bash "$stage/installer.sh"
HOST
install -m 0755 "$stage/host-helper" /usr/local/sbin/pve-script-browser-ssh

directory=/etc/pve-script-browser/ssh
public_key=$(pct exec "$ctid" -- bash -s -- "$directory" "$host" "$host_key" <<'KEY'
set -Eeuo pipefail
directory=$1 host=$2 host_key=$3
install -d -o root -g pve-script-browser -m 0750 "$directory"
if [[ ! -f "$directory/id_ed25519" ]]; then
  stage=$(mktemp -d)
  trap 'rm -rf -- "$stage"' EXIT
  ssh-keygen -q -t ed25519 -N '' -C 'pve-script-browser' -f "$stage/key"
  install -o pve-script-browser -g pve-script-browser -m 0600 "$stage/key" "$directory/id_ed25519"
fi
printf '%s %s\n' "$host" "$host_key" > "$directory/known_hosts"
chown root:pve-script-browser "$directory/known_hosts"
chmod 0640 "$directory/known_hosts"
ssh-keygen -y -f "$directory/id_ed25519" | awk '{print $1, $2}'
KEY
)
if [[ ! "$public_key" =~ ^ssh-ed25519\ [A-Za-z0-9+/=]+$ ]]; then
  echo 'Der öffentliche Schlüssel aus dem Container ist ungültig.' >&2
  exit 1
fi

umask 077
install -d -m 0700 /root/.ssh
authorized=/root/.ssh/authorized_keys
line="from=\"$ct_ip\",restrict,pty,command=\"/usr/local/sbin/pve-script-browser-ssh\" $public_key pve-script-browser-$ctid"
if ! grep -Fx -- "$line" "$authorized" >/dev/null 2>&1; then
  printf '%s\n' "$line" >> "$authorized"
fi

pct exec "$ctid" -- bash -s -- "$directory" "$host" "$ct_ip" <<'GUEST'
set -Eeuo pipefail
directory=$1 host=$2 ct_ip=$3
runuser -u pve-script-browser -- ssh -T -F /dev/null -o BatchMode=yes -o IdentitiesOnly=yes \
  -o StrictHostKeyChecking=yes -o UpdateHostKeys=no -o "UserKnownHostsFile=$directory/known_hosts" \
  -o GlobalKnownHostsFile=/dev/null -o ConnectTimeout=10 -i "$directory/id_ed25519" \
  "root@$host" 'pve-script-browser check'

stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
openssl req -x509 -newkey rsa:3072 -sha256 -noenc -days 365 \
  -subj "/CN=PVE Skriptregal $ct_ip" -addext "subjectAltName=IP:$ct_ip,IP:127.0.0.1" \
  -keyout "$stage/tls.key" -out "$stage/tls.crt" 2>"$stage/openssl.log" || {
    cat "$stage/openssl.log" >&2
    exit 1
  }
token=$(openssl rand -hex 32)
digest=$(printf '%s' "$token" | sha256sum | awk '{print $1}')
printf '{"host":"%s","token_sha256":"%s"}\n' "$host" "$digest" > "$stage/config.json"
for file in tls.key tls.crt config.json; do
  install -o root -g pve-script-browser -m 0640 "$stage/$file" "$directory/$file.new"
  mv -f -- "$directory/$file.new" "$directory/$file"
done
systemctl restart pve-script-browser.service
systemctl is-active --quiet pve-script-browser.service
if [[ ! -f /etc/default/pve-script-browser ]]; then
  for attempt in {1..12}; do
    if curl -fsS --max-time 2 --cacert "$directory/tls.crt" 'https://127.0.0.1:8787/' >/dev/null; then
      break
    fi
    if (( attempt == 12 )); then
      journalctl -u pve-script-browser.service -n 20 --no-pager >&2
      exit 1
    fi
    sleep 1
  done
fi
printf '\nBrowser: https://%s:8787 (Standardport)\n' "$ct_ip"
printf 'Installationsschlüssel: %s\n' "$token"
openssl x509 -in "$directory/tls.crt" -noout -fingerprint -sha256
printf 'Zertifikatsdatei im Container: %s/tls.crt\n' "$directory"
GUEST
