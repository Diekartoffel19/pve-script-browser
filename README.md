# PVE Skriptregal

Ein selbst gehosteter, deutschsprachiger Katalog für die [Proxmox VE Community Scripts](https://github.com/community-scripts/ProxmoxVE). Er läuft in einem Debian-LXC mit Python 3 und systemd. Im Browser kannst du Skripte durchsuchen, Favoriten speichern, den Quellcode öffnen und LXC-, VM- und TurnKey-Installer über ein interaktives SSH-Terminal starten.

## Installation

### Neuen LXC auf dem Proxmox-Host erstellen

Führe den Einzeiler als `root` in der **Shell des Proxmox-Hosts** aus:

```bash
installer=$(curl -fsSL https://raw.githubusercontent.com/Diekartoffel19/pve-script-browser/v0.2.0/install-proxmox.sh) && bash -c "$installer"
```

Er erstellt einen unprivilegierten Debian-12/13-LXC (amd64) mit 1 Kern, 512 MiB RAM, 4 GiB Speicher und Autostart. Standardmäßig verwendet er `vmbr0` mit DHCP, `local` für die Vorlage und den ersten aktiven LXC-Speicher. Host und Container brauchen Internetzugang.

Optional kannst du vor dem Einzeiler eigene Werte setzen, zum Beispiel `export ROOT_STORAGE=local-lvm BRIDGE=vmbr1`. Weitere Optionen sind `CTID`, `TEMPLATE_STORAGE`, `LXC_HOSTNAME` und `LXC_NET`. Für statisches IPv4 kannst du beispielsweise `LXC_NET='name=eth0,bridge=vmbr0,ip=192.168.1.50/24,gw=192.168.1.1'` exportieren und die Adressen an dein Netz anpassen.

### In einem bestehenden Debian-LXC installieren

Führe den Einzeiler als `root` in der **Konsole des Containers** aus:

```bash
apt-get update && apt-get install -y curl ca-certificates && installer=$(curl -fsSL https://raw.githubusercontent.com/Diekartoffel19/pve-script-browser/v0.2.0/install.sh) && bash -c "$installer"
```

Diesen Weg kannst du auch verwenden, um eine vorhandene Instanz zu aktualisieren oder eine unterbrochene Installation im neu angelegten Container fortzusetzen.

### SSH-Installation im Browser aktivieren

Führe diesen Einzeiler als `root` in der **Shell des Proxmox-Hosts** aus. Ersetze `123` durch die ID des Skriptregal-LXC und `192.168.1.10` durch die erreichbare IPv4-Adresse desselben Proxmox-Hosts:

```bash
installer=$(curl -fsSL https://raw.githubusercontent.com/Diekartoffel19/pve-script-browser/v0.2.0/configure-ssh.sh) && CTID=123 PVE_HOST=192.168.1.10 bash -c "$installer"
```

Der Proxmox-Host muss Root-Anmeldung mit SSH-Schlüsseln auf Port 22 erlauben. Der Einzeiler erzeugt einen eigenen Schlüssel im Container, hinterlegt den Ed25519-Hostschlüssel und prüft die Verbindung. Der öffentliche Schlüssel ist auf die Container-IP und einen Startbefehl für versionierte Community-Installer beschränkt. Bei DHCP hilft eine feste Reservierung für den Skriptregal-LXC.

Die Einrichtung zeigt die HTTPS-Adresse, den Installationsschlüssel und den SHA-256-Fingerabdruck des selbstsignierten Zertifikats an. Prüfe den Fingerabdruck im Browser, bevor du das Zertifikat akzeptierst und den Schlüssel eingibst. Bei erneuter Kopplung erhältst du ein neues Zertifikat und einen neuen Installationsschlüssel. Der Dienst ist für dein lokales Verwaltungsnetz vorgesehen.

## Nutzung

Öffne nach der SSH-Einrichtung `https://<CONTAINER-IP>:8787`. Wähle beim gewünschten Skript **Befehl anzeigen** und dann **Per SSH installieren**. Gib den Installationsschlüssel ein. Wähle im Terminal **Advanced Settings**, sofern der Installer dieses Menü anbietet. Dort kannst du je nach Skript beispielsweise LXC-ID, Hostnamen, Speicher für Vorlage und Systemdisk, Bridge, DHCP oder statische IP, VLAN, CPU, RAM und Plattengröße einstellen. Die Eingaben landen direkt im Installer auf dem Proxmox-Host.

Für eine Installation kann jeweils ein SSH-Terminal laufen. Mit `Strg+C` sendest du einen Abbruch an den Installer. Das Schließen des Dialogs lässt das Terminal in der Seite weiterlaufen. Ohne verbundene Seite endet die SSH-Sitzung nach 30 Minuten. Verwende **Quellcode**, um das Skript vor der Ausführung zu prüfen. Host-Werkzeuge kannst du über **Befehl kopieren** in deiner Proxmox-Shell starten.

Ohne SSH-Einrichtung erreichst du den Katalog unter `http://<CONTAINER-IP>:8787`. Für abweichende Bind-Adresse oder Port legst du `/etc/default/pve-script-browser` an und startest den Dienst mit `systemctl restart pve-script-browser` neu.

```ini
PVE_SCRIPT_BIND=0.0.0.0
PVE_SCRIPT_PORT=8787
```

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

Das Terminal verwendet [xterm.js 6.0.0](https://www.npmjs.com/package/@xterm/xterm/v/6.0.0) und [Addon Fit 0.11.0](https://www.npmjs.com/package/@xterm/addon-fit/v/0.11.0). Beide MIT-Lizenztexte liegen in `static/vendor`.
