# PVE Skriptregal

Ein selbst gehosteter, deutschsprachiger Katalog für die [Proxmox VE Community Scripts](https://github.com/community-scripts/ProxmoxVE). Er läuft in einem Debian-LXC mit Python 3 und systemd. Im Browser kannst du LXC-, VM-, TurnKey- und Host-Skripte durchsuchen, Favoriten speichern, den Quellcode öffnen und Installationsbefehle kopieren.

## Installation

### Neuen LXC auf dem Proxmox-Host erstellen

Führe den Einzeiler als `root` in der **Shell des Proxmox-Hosts** aus:

```bash
installer=$(curl -fsSL https://raw.githubusercontent.com/Diekartoffel19/pve-script-browser/v0.1.0/install-proxmox.sh) && bash -c "$installer"
```

Er erstellt einen unprivilegierten Debian-12/13-LXC (amd64) mit 1 Kern, 512 MiB RAM, 4 GiB Speicher und Autostart. Standardmäßig verwendet er `vmbr0` mit DHCP, `local` für die Vorlage und den ersten aktiven LXC-Speicher. Host und Container brauchen Internetzugang.

Optional kannst du vor dem Einzeiler eigene Werte setzen, zum Beispiel `export ROOT_STORAGE=local-lvm BRIDGE=vmbr1`. Weitere Optionen sind `CTID`, `TEMPLATE_STORAGE`, `LXC_HOSTNAME` und `LXC_NET`. Für statisches IPv4 kannst du beispielsweise `LXC_NET='name=eth0,bridge=vmbr0,ip=192.168.1.50/24,gw=192.168.1.1'` exportieren und die Adressen an dein Netz anpassen.

### In einem bestehenden Debian-LXC installieren

Führe den Einzeiler als `root` in der **Konsole des Containers** aus:

```bash
apt-get update && apt-get install -y curl ca-certificates && installer=$(curl -fsSL https://raw.githubusercontent.com/Diekartoffel19/pve-script-browser/v0.1.0/install.sh) && bash -c "$installer"
```

Diesen Weg kannst du auch verwenden, wenn die Installation im neu angelegten Container nach der Erstellung unterbrochen wurde.

## Nutzung

Öffne `http://<CONTAINER-IP>:8787` im LAN. Der Webdienst ist ohne Anmeldung erreichbar. Für abweichende Bind-Adresse oder Port legst du `/etc/default/pve-script-browser` an und startest den Dienst mit `systemctl restart pve-script-browser` neu.

```ini
PVE_SCRIPT_BIND=0.0.0.0
PVE_SCRIPT_PORT=8787
```

Öffne bei einem Skript zuerst den Quellcode. Über **Befehl anzeigen** kannst du anschließend den Befehl in die **Shell des Proxmox-Hosts** übernehmen. Dort laufen die Skripte interaktiv. Das Webinterface speichert Favoriten im Browser und verwaltet keine Proxmox-Zugangsdaten.

Der Katalog prüft beim nächsten Seitenaufruf nach einer Stunde auf Änderungen bei GitHub und verwendet bei einem Ausfall die letzte gespeicherte Liste. Quellcode und kopierter Befehl verweisen auf denselben Git-Commit. Nachgeladene Abhängigkeiten richten sich nach dem jeweiligen Community-Skript.

Den Dienststatus und seine Logs findest du mit:

```bash
systemctl status pve-script-browser
journalctl -u pve-script-browser -n 50 --no-pager
```

## Lokal ausprobieren

```bash
python3 app.py
```

Die Oberfläche ist lokal unter `http://127.0.0.1:8787` erreichbar.
