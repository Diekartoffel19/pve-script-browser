#!/usr/bin/env bash
set -Eeuo pipefail
cd /opt/ProxmoxVE-Local
export PATH=/usr/local/bin:/usr/bin:/bin NEXT_TELEMETRY_DISABLED=1
exec 9>/opt/.pvelocal-catalog.lock
flock 9
release=https://raw.githubusercontent.com/Diekartoffel19/pve-script-browser/v1.1.0
stage=$(mktemp -d /opt/.pvelocal.XXXXXXXX)
trap 'rm -rf -- "$stage"' EXIT
for file in catalog.mjs metadata.json snapshot.json index.py prepare.sh; do
  curl -fsSL --retry 3 --connect-timeout 15 --max-time 90 "$release/$file" -o "$stage/$file"
done
node --check "$stage/catalog.mjs"
python3 -m json.tool "$stage/snapshot.json" >/dev/null
if [[ ! -f .next/BUILD_ID ]]; then
  bash "$stage/prepare.sh"
  node_modules/.bin/next build --webpack
elif [[ ! -f .next/pvelocal-catalog-1.1 ]]; then
  # Build independently while the existing instance keeps serving its current assets.
  mkdir "$stage/build"
  cp -a src public prisma package*.json *.config.* tsconfig.json .env "$stage/build/"
  ln -s "$PWD/node_modules" "$stage/build/node_modules"
  (
    cd "$stage/build"
    bash "$stage/prepare.sh"
    node_modules/.bin/next build --webpack
  )
  test -f "$stage/build/.next/BUILD_ID"
fi

for file in catalog.mjs metadata.json snapshot.json index.py; do
  install -m 0644 "$stage/$file" "$file.new"
  mv -f "$file.new" "$file"
done
cat > /etc/systemd/system/pvelocal-catalog.service <<'UNIT'
[Unit]
Description=PVE Scripts Local community catalog
Before=pvescriptslocal.service

[Service]
WorkingDirectory=/opt/ProxmoxVE-Local
StateDirectory=pvelocal-catalog
ExecStart=/usr/local/bin/node catalog.mjs
Restart=on-failure
DynamicUser=yes

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable pvelocal-catalog.service
systemctl restart pvelocal-catalog.service
curl -fsS --retry 10 --retry-connrefused --retry-delay 1 --max-time 5 \
  'http://127.0.0.1:3198/api/collections/script_scripts/records?perPage=1' |
  node -e 'const n=JSON.parse(require("fs").readFileSync(0,"utf8")).totalItems; if (!(n>=700)) process.exit(1); console.log(n,"Skripte verfügbar")'
sed -i 's|^PB_URL=.*|PB_URL="http://127.0.0.1:3198"|' .env
if [[ -f "$stage/build/.next/BUILD_ID" ]]; then
  mv .next "$stage/previous"
  if ! mv "$stage/build/.next" .next; then
    mv "$stage/previous" .next
    exit 1
  fi
  bash "$stage/prepare.sh"
fi
if [[ -f /etc/systemd/system/pvescriptslocal.service ]]; then
  check_app() {
    systemctl restart pvescriptslocal.service &&
      curl -sS --retry 15 --retry-connrefused --retry-delay 1 --max-time 15 \
        'http://127.0.0.1:3000/api/trpc/scripts.getScriptCardsWithCategories' -o /dev/null -w '%{http_code}' |
        grep -Eq '^(200|401|403)$'
  }
  if ! check_app; then
    if [[ -d "$stage/previous" ]]; then
      mv .next "$stage/failed"
      mv "$stage/previous" .next
      systemctl restart pvescriptslocal.service
    fi
    exit 1
  fi
fi
touch .next/pvelocal-catalog-1.1
