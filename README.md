# PVE Scripts Local für Proxmox

Auf dem **Proxmox-Host** als root ausführen, um einen neuen Debian-LXC mit der Original-App anzulegen.

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/Diekartoffel19/pve-script-browser/v1.0.1/install.sh)"
```

Nach dem Build zeigt der Installer die Adresse `http://<LXC-IP>:3000` an. Öffne sie im Verwaltungsnetz und richte die Anmeldung ein. In der Serververwaltung kannst du Proxmox-Hosts mit SSH-Passwort oder Schlüssel hinzufügen.

## SSH-Verbindung bei bestehender Installation reparieren

Auf dem Proxmox-Host als root ausführen. Das Skript findet den laufenden App-Container und ergänzt fehlende SSH-Werkzeuge. Bei mehreren Installationen die gewünschte ID mit `export CTID=123` auswählen.

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/Diekartoffel19/pve-script-browser/v1.0.1/repair-ssh.sh)"
```

In der Servermaske die IP des Proxmox-Hosts, den SSH-Benutzernamen (z. B. `root`) und den SSH-Port (standardmäßig `22`) eintragen und die Verbindung testen.

## Technische Details

Der Installer erstellt einen unprivilegierten Debian-12/13-Container für amd64 mit 2 Kernen, 4 GiB RAM, 1 GiB Swap und 12 GiB Speicher. Er nutzt DHCP auf `vmbr0`, Vorlagen auf `local` und den ersten aktiven LXC-Speicher. Bei Bedarf vor dem Aufruf `BRIDGE`, `LXC_NET`, `TEMPLATE_STORAGE`, `ROOT_STORAGE`, `LXC_HOSTNAME` oder `CTID` exportieren.

Der Quellcode stammt direkt aus dem [archivierten Originalprojekt](https://github.com/community-scripts/ProxmoxVE-Local/tree/df783e636a3b16ff6121e84aa66399d30f4e131f). Falls dessen PocketBase-Dienst bei der Installation ausfällt, liest ein lokaler Dienst die mitgelieferten JSON-Skriptdaten mit den [archivierten Kategorien](https://github.com/community-scripts/ProxmoxVE-Frontend-Archive/blob/main/public/json/metadata.json). Dieser Stand ist statisch. Downloads und Installationen brauchen weiterhin erreichbare externe Quellen.
