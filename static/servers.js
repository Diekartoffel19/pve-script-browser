"use strict";

const byId = (id) => document.getElementById(id);
const adminLogin = byId("admin-login");
const serverStatus = byId("servers-status");
const hostStatus = byId("host-status");
const hostDialog = byId("server-dialog");
const serverForm = byId("server-form");
const hostFormStatus = byId("server-form-status");
const hostList = byId("server-list");
const hostActions = {start: "Starten", shutdown: "Herunterfahren", reboot: "Neu starten"};
let savedServers = [];
let selectedHost = "";
let editingHost = "";
let pairingKey = "";
let displayedHost = "";
let inventoryRequest = 0;
let guestOperations = 0;

function setPage(page) {
  byId("servers-page").hidden = page !== "servers";
  byId("catalog-page").hidden = page !== "catalog";
  for (const button of document.querySelectorAll(".page-nav button")) {
    if (button.dataset.page === page) button.setAttribute("aria-current", "page");
    else button.removeAttribute("aria-current");
  }
}

function showHostList() {
  const buttons = savedServers.map((record) => {
    const button = document.createElement("button");
    const name = document.createElement("span");
    const address = document.createElement("span");
    button.type = "button";
    button.setAttribute("aria-pressed", record.id === selectedHost);
    name.textContent = record.name;
    address.textContent = record.host;
    address.className = "count";
    button.append(name, address);
    button.addEventListener("click", () => selectHost(record.id));
    return button;
  });
  hostList.replaceChildren(...buttons);
  byId("server-workspace").hidden = !buttons.length;
  serverStatus.textContent = buttons.length ? "" : "Füge deinen ersten Proxmox-Server hinzu.";
}

function selectHost(id, inventory) {
  selectedHost = id;
  const record = savedServers.find((server) => server.id === id);
  showHostList();
  byId("server-details").hidden = !record;
  if (!record) return;
  byId("host-name").textContent = record.name;
  byId("host-web").href = "https://" + record.host + ":8006";
  if (displayedHost !== id) drawInventory({});
  if (inventory) displayInventory(id, inventory);
  else void refreshHost(id);
}

function displayInventory(id, inventory) {
  if (id !== selectedHost) return;
  displayedHost = id;
  drawInventory(inventory);
  hostStatus.textContent = "Verbunden · " + new Date().toLocaleTimeString("de-DE", {hour: "2-digit", minute: "2-digit"});
}

async function refreshHost(id) {
  if (!id) return;
  const refresh = byId("refresh-host");
  const request = ++inventoryRequest;
  refresh.disabled = true;
  hostStatus.textContent = "Lade Proxmox-Übersicht …";
  try {
    const inventory = await authenticatedRequest("hosts/inventory", {id});
    if (request === inventoryRequest) displayInventory(id, inventory);
  } catch (error) {
    if (request === inventoryRequest && id === selectedHost) {
      hostStatus.textContent = error.message;
      drawInventory({});
    }
  } finally {
    if (request === inventoryRequest) refresh.disabled = false;
  }
}

function drawInventory(inventory) {
  const resources = inventory.resources || [];
  const nodes = resources.filter((row) => row.type === "node");
  const guests = resources.filter((row) => ["qemu", "lxc"].includes(row.type) && !Number(row.template || 0));
  const storage = resources.filter((row) => row.type === "storage");
  const metrics = [
    [nodes.length, "Nodes"],
    [guests.filter((row) => row.status === "running").length + " / " + guests.length, "Gäste aktiv"],
    [nodes.filter((row) => row.status === "online").length, "Nodes online"],
  ].map(([number, label]) => {
    const item = document.createElement("div");
    const value = document.createElement("strong");
    value.textContent = number;
    item.append(value, label);
    return item;
  });
  byId("host-metrics").replaceChildren(...metrics);
  byId("guest-list").replaceChildren(...guests.map(guestRow));
  const gibibytes = (bytes) => (Number(bytes || 0) / (1024 ** 3)).toLocaleString("de-DE", {maximumFractionDigits: 1});
  resourceList("storage-list", storage.map((row) =>
    [row.storage, row.node, gibibytes(row.disk) + " / " + gibibytes(row.maxdisk) + " GiB"].filter(Boolean).join(" · ")));
  const networks = (inventory.network || []).filter((row) => ["bridge", "OVSBridge", "vlan", "bond"].includes(row.type));
  resourceList("network-list", networks.map((row) =>
    [row.iface, row.cidr || row.address, row.bridge_ports || row.type].filter(Boolean).join(" · ")));
}

function resourceList(id, values) {
  const elements = (values.length ? values : ["Keine Einträge"]).map((value) => {
    const item = document.createElement("li");
    item.textContent = value;
    return item;
  });
  byId(id).replaceChildren(...elements);
}

function guestRow(guest) {
  const row = document.createElement("tr");
  const statusText = {running: "Läuft", stopped: "Gestoppt", paused: "Pausiert"};
  for (const value of [
    guest.vmid + " · " + (guest.name || (guest.type === "lxc" ? "LXC" : "VM")),
    guest.node, statusText[guest.status] || guest.status || "Unbekannt",
  ]) {
    const cell = document.createElement("td");
    cell.textContent = value;
    row.append(cell);
  }
  const actions = document.createElement("td");
  actions.className = "guest-actions";
  const available = guest.status === "running" ? ["shutdown", "reboot"] : guest.status === "stopped" ? ["start"] : [];
  for (const action of available) {
    const button = document.createElement("button");
    button.className = "button";
    button.type = "button";
    button.textContent = hostActions[action];
    button.addEventListener("click", () => operateGuest(row, guest, action));
    actions.append(button);
  }
  row.append(actions);
  return row;
}

async function operateGuest(row, guest, action) {
  const id = selectedHost;
  if (action !== "start" && !window.confirm(hostActions[action] + " für " + (guest.name || guest.vmid) + "?")) return;
  const buttons = row.querySelectorAll("button");
  guestOperations += 1;
  for (const button of buttons) button.disabled = true;
  const fields = {id, node: guest.node};
  hostStatus.textContent = hostActions[action] + " · " + (guest.name || guest.vmid);
  try {
    const {task} = await authenticatedRequest("hosts/power", {...fields, kind: guest.type, vmid: guest.vmid, action});
    for (let attempt = 0; attempt < 30; attempt += 1) {
      const state = await authenticatedRequest("hosts/task", {...fields, task});
      if (state.status === "stopped") {
        if (state.exit !== "OK") throw new Error("Proxmox-Aufgabe fehlgeschlagen · " + (state.exit || "unbekannter Fehler"));
        if (selectedHost === id) {
          await refreshHost(id);
          if (selectedHost === id && hostStatus.textContent.startsWith("Verbunden")) {
            hostStatus.textContent += " · Aufgabe abgeschlossen";
          }
        }
        return;
      }
      await pause(1500);
    }
    if (selectedHost === id) hostStatus.textContent = "Die Proxmox-Aufgabe läuft weiter. Aktualisiere die Übersicht.";
  } catch (error) {
    if (selectedHost === id) hostStatus.textContent = error.message;
  } finally {
    guestOperations -= 1;
    for (const button of buttons) button.disabled = false;
  }
}

function updatePairingCommand() {
  const source = byId("pair-source").value.trim();
  const command = byId("pair-command");
  const valid = /^(?:\d{1,3}\.){3}\d{1,3}$/.test(source)
    && source.split(".").every((part) => Number(part) <= 255);
  command.value = valid && pairingKey
    ? 'installer=$(curl -fsSL https://raw.githubusercontent.com/Diekartoffel19/pve-script-browser/v0.3.0/authorize-host.sh) && bash -c "$installer" -- ' + source + " '" + pairingKey + "'"
    : "";
  byId("copy-pair").disabled = !command.value;
}

function editHost(record) {
  editingHost = record?.id || "";
  serverForm.reset();
  byId("server-dialog-title").textContent = record ? "Server bearbeiten" : "Server hinzufügen";
  byId("remove-host").hidden = !record;
  hostFormStatus.textContent = "";
  for (const field of ["name", "host", "port", "key"]) {
    if (record) serverForm.elements[field].value = record[field];
  }
  byId("pair-source").value = /^(?:\d{1,3}\.){3}\d{1,3}$/.test(location.hostname) ? location.hostname : "";
  updatePairingCommand();
  hostDialog.showModal();
}

adminLogin.addEventListener("submit", async (event) => {
  event.preventDefault();
  token = byId("admin-key").value;
  try {
    const result = await authenticatedRequest("hosts");
    savedServers = result.servers;
    pairingKey = result.publicKey;
    adminLogin.hidden = true;
    byId("admin-key").value = "";
    byId("add-server").hidden = false;
    selectHost(savedServers[0]?.id || "");
  } catch (error) {
    token = "";
    serverStatus.textContent = error.message;
  }
});

serverForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  const form = Object.fromEntries(new FormData(serverForm));
  const button = byId("save-host");
  button.disabled = true;
  hostFormStatus.textContent = "Prüfe SSH und Proxmox …";
  try {
    const {server, inventory} = await authenticatedRequest("hosts/save", {
      name: form.name, host: form.host.trim(), port: Number(form.port), key: form.key, id: editingHost,
    });
    savedServers = [...savedServers.filter((record) => record.id !== server.id), server];
    selectHost(server.id, inventory);
    hostDialog.close();
  } catch (error) {
    hostFormStatus.textContent = error.message;
  } finally {
    button.disabled = false;
  }
});

byId("remove-host").addEventListener("click", async () => {
  const record = savedServers.find((server) => server.id === editingHost);
  if (!record || !window.confirm(record.name + " aus der Serverliste entfernen?")) return;
  try {
    await authenticatedRequest("hosts/remove", {id: record.id});
    savedServers = savedServers.filter((server) => server.id !== record.id);
    selectHost(savedServers[0]?.id || "");
    hostDialog.close();
  } catch (error) {
    hostFormStatus.textContent = error.message;
  }
});
byId("add-server").addEventListener("click", () => editHost());
byId("edit-host").addEventListener("click", () => editHost(savedServers.find((record) => record.id === selectedHost)));
byId("refresh-host").addEventListener("click", () => refreshHost(selectedHost));
byId("pair-source").addEventListener("input", updatePairingCommand);
byId("copy-pair").addEventListener("click", async () => {
  const command = byId("pair-command");
  try {
    await navigator.clipboard.writeText(command.value);
    hostFormStatus.textContent = "Kopplungsbefehl kopiert.";
  } catch {
    command.select();
    hostFormStatus.textContent = "Kopiere den markierten Befehl mit Strg+C oder ⌘C.";
  }
});
for (const button of document.querySelectorAll(".page-nav button")) {
  button.addEventListener("click", () => setPage(button.dataset.page));
}
setInterval(() => {
  if (!document.hidden && !byId("servers-page").hidden && selectedHost && !guestOperations && !byId("refresh-host").disabled) {
    void refreshHost(selectedHost);
  }
}, 30000);
fetch("/api/status").then((response) => response.json()).then(({secure}) => {
  adminLogin.hidden = !secure;
  serverStatus.textContent = secure ? "" : "Die Serververwaltung benötigt die HTTPS-Einrichtung des Installers.";
}).catch(() => {
  serverStatus.textContent = "Serververwaltung ist nicht erreichbar.";
});
