# PVE Skriptregal

Eine selbst gehostete Oberfläche für Proxmox-Server und die [Proxmox VE Community Scripts](https://github.com/community-scripts/ProxmoxVE). Füge Hosts in der Weboberfläche hinzu, sieh VMs, LXC-Container, Speicher und Netzwerk ein und starte Community-Installer auf einem ausgewählten Server. Das Skriptregal läuft in einem Debian-LXC mit Python 3 und systemd.

## Installation

### Neuen LXC auf dem Proxmox-Host erstellen

Führe den Einzeiler als `root` in der **Shell des Proxmox-Hosts** aus:

```bash
installer=$(curl -fsSL https://raw.githubusercontent.com/Diekartoffel19/pve-script-browser/v0.3.0/install-proxmox.sh) && bash -c "$installer"
```

Er erstellt einen unprivilegierten Debian-12/13-LXC (amd64) mit 1 Kern, 512 MiB RAM, 4 GiB Speicher und Autostart. Standardmäßig verwendet er `vmbr0` mit DHCP, `local` für die Vorlage und den ersten aktiven LXC-Speicher. Host und Container brauchen Internetzugang.

Optional kannst du vor dem Einzeiler eigene Werte setzen, zum Beispiel `export ROOT_STORAGE=local-lvm BRIDGE=vmbr1`. Weitere Optionen sind `CTID`, `TEMPLATE_STORAGE`, `LXC_HOSTNAME` und `LXC_NET`. Für statisches IPv4 kannst du beispielsweise `LXC_NET='name=eth0,bridge=vmbr0,ip=192.168.1.50/24,gw=192.168.1.1'` exportieren und die Adressen an dein Netz anpassen.

### In einem bestehenden Debian-LXC installieren

Führe den Einzeiler als `root` in der **Konsole des Containers** aus:

```bash
apt-get update && apt-get install -y curl ca-certificates && installer=$(curl -fsSL https://raw.githubusercontent.com/Diekartoffel19/pve-script-browser/v0.3.0/install.sh) && bash -c "$installer"
```

Diesen Weg kannst du auch verwenden, um eine vorhandene Instanz zu aktualisieren oder eine unterbrochene Installation im neu angelegten Container fortzusetzen.

### Server über die Weboberfläche hinzufügen

1. Öffne `https://<CONTAINER-IP>:8787`. Der Installer zeigt dir den Installationsschlüssel und den SHA-256-Fingerabdruck des selbstsignierten Zertifikats. Vergleiche den Fingerabdruck im Browser, bevor du das Zertifikat akzeptierst und den Schlüssel eingibst.
2. Wähle **Server hinzufügen** und gib einen Namen, die IPv4 des Proxmox-Hosts und bei Bedarf den abweichenden SSH-Port ein.
3. Trage die IPv4 ein, über die der Skriptregal-Container den jeweiligen Host erreicht. Führe den generierten Kopplungsbefehl einmal als `root` auf diesem Proxmox-Host aus. Kopiere den ausgegebenen öffentlichen Hostschlüssel zurück in die Servermaske und klicke auf **Verbindung prüfen und speichern**.

Der Host muss Root-Anmeldung mit SSH-Schlüsseln erlauben. Die Kopplung verwendet den öffentlichen Schlüssel der App und beschränkt ihn auf die Quell-IP sowie die vorgesehenen Verwaltungs- und Installationsbefehle. Die App prüft den Hostschlüssel bei jeder Verbindung. Bei DHCP hilft eine feste Reservierung für den Skriptregal-LXC. Die Serverliste wird im LXC gespeichert und bleibt nach einem Neustart erhalten.

## Nutzung

Unter **Server** findest du den Status der Nodes, VMs und Container, die Speicherbelegung und die Bridge-, VLAN- und Bond-Schnittstellen des verbundenen Hosts. Du kannst Gäste starten, herunterfahren und neu starten. **Proxmox öffnen** führt zur Verwaltungsoberfläche des jeweiligen Hosts.

Im **Skriptkatalog** wählst du **Befehl anzeigen**, dann **Per SSH installieren** und den Zielserver. Wähle im Terminal **Advanced Settings**, sofern der Installer dieses Menü anbietet. Dort kannst du je nach Skript beispielsweise LXC-ID, Hostnamen, Speicher für Vorlage und Systemdisk, Bridge, DHCP oder statische IP, VLAN, CPU, RAM und Plattengröße einstellen.

Für eine Installation kann jeweils ein SSH-Terminal laufen. Mit `Strg+C` sendest du einen Abbruch an den Installer. Das Schließen des Dialogs lässt das Terminal in der Seite weiterlaufen. Ohne verbundene Seite endet die SSH-Sitzung nach 30 Minuten. Verwende **Quellcode**, um das Skript vor der Ausführung zu prüfen. Host-Werkzeuge kannst du über **Befehl kopieren** in deiner Proxmox-Shell starten.

Eine vorhandene SSH-Kopplung aus Version 0.2 erscheint nach dem Upgrade in der Serverliste. Öffne bei diesem Eintrag **Bearbeiten** und führe den dortigen Kopplungsbefehl auf dem Host erneut aus. Er aktualisiert die Verwaltungsbefehle auf dem Host. Dein bestehender Installationsschlüssel bleibt gültig. Verwende für einen neuen Schlüssel beim Update `RESET_WEB_KEY=1 bash -c "$installer"`.

Für abweichende Bind-Adresse oder Port legst du `/etc/default/pve-script-browser` an und startest den Dienst mit `systemctl restart pve-script-browser` neu.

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
