"use strict";

const categories = {ct: "LXC", vm: "VM", "tools/pve": "Host", turnkey: "TurnKey"};
const list = document.querySelector("#script-list");
const search = document.querySelector("#search");
const filters = document.querySelector("#filters");
const template = document.querySelector("#script-template");
const status = document.querySelector("#catalog-status");
const empty = document.querySelector("#empty");
const retry = document.querySelector("#retry");
const more = document.querySelector("#more");
const dialog = document.querySelector("#command-dialog");
const command = document.querySelector("#command");
const copyStatus = document.querySelector("#copy-status");
const openSSH = document.querySelector("#open-ssh");
const pageSize = 40;
const repository = "community-scripts/ProxmoxVE";
let catalog = null;
let filter = "all";
let limit = pageSize;
const favorites = new Set();

try {
  for (const path of JSON.parse(localStorage.getItem("pve-favorites") || "[]")) {
    favorites.add(path);
  }
} catch {
  // The catalog also works when browser storage is disabled.
}

function sourceUrl(script) {
  return "https://github.com/" + repository + "/blob/" + catalog.revision + "/" + script.path;
}

function showCommand(script) {
  const url = "https://raw.githubusercontent.com/" + repository + "/" + catalog.revision + "/" + script.path;
  document.querySelector("#command-title").textContent = script.name;
  document.querySelector("#command-source").href = sourceUrl(script);
  command.value = 'script=$(curl -fsSL ' + url + ') && bash -c "$script"';
  copyStatus.textContent = "";
  openSSH.hidden = !catalog.ssh || !["ct", "vm", "turnkey"].includes(script.category);
  openSSH.onclick = () => {
    dialog.close();
    openInstaller(script, catalog.revision);
  };
  dialog.showModal();
}

function updateFavorite(button, script) {
  const selected = favorites.has(script.path);
  button.textContent = selected ? "★" : "☆";
  button.setAttribute("aria-pressed", selected);
  button.setAttribute("aria-label", selected ? "Aus Favoriten entfernen" : "Zu Favoriten hinzufügen");
}

function updateCounts() {
  const counts = {all: catalog.scripts.length, favorites: 0};
  for (const script of catalog.scripts) {
    counts[script.category] = (counts[script.category] || 0) + 1;
    if (favorites.has(script.path)) counts.favorites += 1;
  }
  for (const button of filters.querySelectorAll("button")) {
    button.querySelector(".count").textContent = counts[button.dataset.filter] || 0;
  }
}

function render() {
  if (!catalog) return;
  const terms = search.value.toLowerCase().trim().split(/\s+/);
  const matches = catalog.scripts.filter((script) => {
    const inCategory = filter === "all" || script.category === filter
      || (filter === "favorites" && favorites.has(script.path));
    return inCategory && terms.every((term) => script.path.includes(term));
  });
  const items = document.createDocumentFragment();
  for (const script of matches.slice(0, limit)) {
    const card = template.content.cloneNode(true);
    const tag = card.querySelector(".tag");
    tag.textContent = categories[script.category];
    tag.dataset.category = script.category;
    card.querySelector("h3").textContent = script.name;
    card.querySelector(".path").textContent = script.path;
    card.querySelector(".source").href = sourceUrl(script);
    const show = card.querySelector(".show-command");
    show.setAttribute("aria-label", "Befehl für " + script.name + " anzeigen");
    show.addEventListener("click", () => showCommand(script));
    const favorite = card.querySelector(".favorite");
    updateFavorite(favorite, script);
    favorite.addEventListener("click", () => {
      if (!favorites.delete(script.path)) favorites.add(script.path);
      try {
        localStorage.setItem("pve-favorites", JSON.stringify([...favorites]));
      } catch {
        // Keep favorites in memory for the current session.
      }
      updateCounts();
      if (filter === "favorites") {
        render();
        filters.querySelector('[data-filter="favorites"]').focus();
      } else {
        updateFavorite(favorite, script);
      }
    });
    items.append(card);
  }
  list.replaceChildren(items);
  document.querySelector("#result-count").textContent = matches.length + (matches.length === 1 ? " Skript" : " Skripte");
  empty.hidden = matches.length > 0;
  empty.textContent = filter === "favorites" && !search.value.trim()
    ? "Markiere ein Skript mit dem Stern, um es hier zu speichern."
    : "Keine Skripte gefunden.";
  more.hidden = matches.length <= limit;
}

async function loadCatalog() {
  status.textContent = "Katalog wird geladen …";
  retry.hidden = true;
  empty.hidden = true;
  try {
    const response = await fetch("/api/catalog");
    if (!response.ok) throw new Error("catalog unavailable");
    catalog = await response.json();
    document.querySelector("#setup-ssh").hidden = catalog.ssh;
    const updated = new Intl.DateTimeFormat("de-DE", {dateStyle: "medium", timeStyle: "short"})
      .format(catalog.updated * 1000);
    status.textContent = (catalog.stale ? "Zwischengespeichert · " : "Stand ") + updated;
    updateCounts();
    render();
  } catch {
    status.textContent = "Katalog nicht erreichbar";
    empty.textContent = "Prüfe die Internetverbindung des Containers und versuche es erneut.";
    empty.hidden = false;
    retry.hidden = false;
  }
}

filters.addEventListener("click", (event) => {
  const button = event.target.closest("button");
  if (!button) return;
  filters.querySelector('[aria-pressed="true"]').setAttribute("aria-pressed", "false");
  button.setAttribute("aria-pressed", "true");
  filter = button.dataset.filter;
  limit = pageSize;
  document.querySelector("#result-title").textContent = button.firstElementChild.textContent;
  render();
});
search.addEventListener("input", () => {
  limit = pageSize;
  render();
});
more.addEventListener("click", () => {
  const firstNew = limit;
  limit += pageSize;
  render();
  list.children[firstNew]?.querySelector(".source").focus();
});
retry.addEventListener("click", loadCatalog);
document.querySelector("#copy").addEventListener("click", async () => {
  try {
    if (navigator.clipboard) {
      await navigator.clipboard.writeText(command.value);
    } else {
      command.select();
      if (!document.execCommand("copy")) throw new Error("copy unavailable");
    }
    copyStatus.textContent = "Befehl kopiert.";
  } catch {
    command.focus();
    command.select();
    copyStatus.textContent = "Befehl markiert. Kopiere ihn mit Strg+C oder ⌘C.";
  }
});

loadCatalog();
