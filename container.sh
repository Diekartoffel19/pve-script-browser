#!/usr/bin/env bash
set -Eeuo pipefail
app=/opt/ProxmoxVE-Local
source_commit=df783e636a3b16ff6121e84aa66399d30f4e131f
release=https://raw.githubusercontent.com/Diekartoffel19/pve-script-browser/v1.0.1
if (( EUID != 0 )) || command -v pveversion >/dev/null || [[ -e "$app" ]]; then
  echo 'Für die Erstinstallation in einem neuen Debian-LXC vorgesehen.' >&2
  exit 1
fi
export DEBIAN_FRONTEND=noninteractive
apt-get -o Acquire::Retries=3 update
apt-get -o Acquire::Retries=3 install -y --no-install-recommends ca-certificates curl git openssh-client \
  build-essential python3 openssl xz-utils iproute2 sshpass expect rsync
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
download() {
  curl -fsSL --retry 3 --connect-timeout 15 --max-time 300 "$1" -o "$2"
}
cd "$stage"
download https://nodejs.org/dist/v24.24.0/node-v24.24.0-linux-x64.tar.xz node.tar.xz
echo 'e18f625c59096773a08eabc889e41a9b44a265478ca3ad36441b66f8216dde17  node.tar.xz' | sha256sum -c -
tar -xJf node.tar.xz --strip-components=1 -C /usr/local
export PATH=/usr/local/bin:/usr/bin:/bin
download "https://codeload.github.com/community-scripts/ProxmoxVE-Local/tar.gz/$source_commit" source.tgz
echo '8461fe77c1931809ad553a47eacc46b53a09cc9c02c13e857598b74ebc3a52d7  source.tgz' | sha256sum -c -
mkdir -p "$app/data"
tar -xzf source.tgz --strip-components=1 --no-same-owner -C "$app"
cd "$app"
install -m 0600 .env.example .env
sed -i "s/^JWT_SECRET=.*/JWT_SECRET=$(openssl rand -hex 48)/" .env
export NEXT_TELEMETRY_DISABLED=1
npm ci --include=dev --no-audit --no-fund
node_modules/.bin/prisma migrate deploy
node_modules/.bin/next build --webpack

if ! curl -fsS --max-time 12 'https://db.community-scripts.org/api/collections/script_scripts/records?perPage=1&fields=slug' |
  node -e 'if (!JSON.parse(require("fs").readFileSync(0, "utf8")).items[0]?.slug) process.exit(1)' 2>/dev/null; then
  echo 'Katalogdienst unerreichbar. Verwende die mitgelieferten Skriptdaten.'
  download "$release/catalog.mjs" catalog.mjs
  download "$release/metadata.json" metadata.json
  sed -i 's|^PB_URL=.*|PB_URL="http://127.0.0.1:3198"|' .env
  cat > /etc/systemd/system/pvelocal-catalog.service <<'UNIT'
[Unit]
Description=PVE Scripts Local catalog snapshot
Before=pvescriptslocal.service

[Service]
WorkingDirectory=/opt/ProxmoxVE-Local
ExecStart=/usr/local/bin/node catalog.mjs
Restart=on-failure
DynamicUser=yes

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable --now pvelocal-catalog.service
fi
cat > /etc/systemd/system/pvescriptslocal.service <<'UNIT'
[Unit]
Description=PVE Scripts Local
After=network-online.target
Wants=network-online.target

[Service]
WorkingDirectory=/opt/ProxmoxVE-Local
Environment=NODE_ENV=production
Environment=PORT=3000
Environment=NEXT_TELEMETRY_DISABLED=1
ExecStart=/usr/local/bin/node --import tsx server.js
Restart=on-failure
RestartSec=5
UMask=0077

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now pvescriptslocal.service
for attempt in {1..45}; do
  if curl -fs --max-time 5 http://127.0.0.1:3000/ >/dev/null; then
    address=$(ip -o -4 addr show scope global | awk 'NR==1 {split($4,a,"/"); print a[1]}')
    printf '\nPVE Scripts Local: http://%s:3000\n' "$address"
    exit 0
  fi
  sleep 2
done
journalctl -u pvescriptslocal.service -n 30 --no-pager >&2
exit 1
