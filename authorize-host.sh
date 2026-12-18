#!/usr/bin/env bash
set -Eeuo pipefail

source_ip=${1:-}
public_key=${2:-}
if (( EUID != 0 )) || ! command -v pveversion >/dev/null; then
  echo 'Als root auf dem Proxmox-Host ausführen.' >&2
  exit 1
fi
if [[ ! "$source_ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ || ! "$public_key" =~ ^ssh-ed25519\ AAAAC3NzaC1lZDI1NTE5AAAAI[A-Za-z0-9+/]{43}$ ]]; then
  echo 'Eine Container-IPv4-Adresse und einen öffentlichen Ed25519-Schlüssel angeben.' >&2
  exit 1
fi
host_key=$(awk 'NR == 1 {print $1, $2}' /etc/ssh/ssh_host_ed25519_key.pub)
if [[ "$host_key" != ssh-ed25519\ * ]]; then
  echo 'Dieser Host benötigt einen Ed25519-Hostschlüssel.' >&2
  exit 1
fi

setup=$(mktemp)
trap 'rm -f -- "$setup"' EXIT
cat > "$setup" <<'HOST'
#!/usr/bin/env bash
set -Eeuo pipefail
readonly request=${SSH_ORIGINAL_COMMAND:-}

case "$request" in
  'pve-script-browser check')
    printf 'PVE-Skriptregal SSH OK\n'
    exit 0
    ;;
  'pve-script-browser inventory')
    node=$(hostname -s)
    resources=$(pvesh get /cluster/resources --output-format json)
    network=$(pvesh get "/nodes/$node/network" --output-format json 2>/dev/null) || network='null'
    printf '{"resources":%s,"network":%s}\n' "$resources" "$network"
    exit 0
    ;;
esac
if [[ "$request" =~ ^pve-script-browser\ power\ ([A-Za-z0-9][A-Za-z0-9.-]{0,62})\ (qemu|lxc)\ ([1-9][0-9]{2,8})\ (start|shutdown|reboot)$ ]]; then
  exec pvesh create "/nodes/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/${BASH_REMATCH[3]}/status/${BASH_REMATCH[4]}" --output-format json
fi
if [[ "$request" =~ ^pve-script-browser\ task\ ([A-Za-z0-9][A-Za-z0-9.-]{0,62})\ (UPID:[A-Za-z0-9:._@!+-]{10,400})$ ]]; then
  exec pvesh get "/nodes/${BASH_REMATCH[1]}/tasks/${BASH_REMATCH[2]}/status" --output-format json
fi
if [[ ! "$request" =~ ^pve-script-browser\ ([a-f0-9]{40})\ ((ct|vm|turnkey)/[a-z0-9][a-z0-9._-]*\.sh)$ ]]; then
  echo 'Dieser Schlüssel ist für Proxmox-Verwaltung und Community-Installer eingerichtet.' >&2
  exit 1
fi
revision=${BASH_REMATCH[1]} path=${BASH_REMATCH[2]}
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
curl -fLSs --retry 2 --connect-timeout 15 --max-time 90 \
  "https://raw.githubusercontent.com/community-scripts/ProxmoxVE/$revision/$path" -o "$stage/installer.sh"
cd /root
bash "$stage/installer.sh"
HOST
install -m 0755 "$setup" /usr/local/sbin/pve-script-browser-ssh

umask 077
install -d -m 0700 /root/.ssh
authorized=/root/.ssh/authorized_keys
line="from=\"$source_ip\",restrict,pty,command=\"/usr/local/sbin/pve-script-browser-ssh\" $public_key pve-script-browser"
if ! grep -Fx -- "$line" "$authorized" >/dev/null 2>&1; then
  printf '%s\n' "$line" >> "$authorized"
fi
printf 'Diesen öffentlichen Hostschlüssel in der Servermaske einfügen:\n%s\n' "$host_key"
