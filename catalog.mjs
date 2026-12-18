// PocketBase-compatible catalog backed by the current ProxmoxVE repository.
import { readFileSync, readdirSync, writeFileSync, renameSync } from "node:fs";
import { execFile } from "node:child_process";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { createServer } from "node:http";

const readJSON = (file) => JSON.parse(readFileSync(file, "utf8"));
const categories = readJSON(new URL("./metadata.json", import.meta.url)).categories
  .map((category) => ({ ...category, id: String(category.id) }));
const archived = new Map();
for (const file of readdirSync("scripts/json")) {
  if (!file.endsWith(".json")) continue;
  const entry = readJSON("scripts/json/" + file);
  if (!entry.slug || !entry.name || !entry.type) continue;
  archived.set(entry.slug, entry);
}

function buildCollections(index) {
  const scripts = [];
  const slugs = new Set();
  const containerNames = new Set(index.filter((item) => item.type === "ct").map((item) => item.slug));
  for (const item of index) {
    const duplicate = item.type === "addon" && containerNames.has(item.slug);
    const slug = duplicate ? "addon--" + item.slug : item.slug;
    if (slugs.has(slug)) throw new Error("Duplicate script: " + slug);
    slugs.add(slug);
    const entry = archived.get(slug) || {};
    const categoryIds = (entry.categories || []).map(String);
    if (!categoryIds.length) categoryIds.push(item.type === "pve" ? "1" : item.type === "vm" ? "2" : "0");
    const method = entry.install_methods?.find((method) => method.script === item.path);
    const resources = {...method?.resources};
    for (const [field, value] of Object.entries(item.resources)) {
      if (value || !resources[field]) resources[field] = value;
    }
    const name = entry.name || item.name;
    scripts.push({
      ...entry, id: slug, slug, type: item.type,
      name: duplicate ? name + " (Add-on)" : name,
      description: entry.description || item.tags.filter(Boolean).join(" · ") || item.path,
      platforms: ["pve"], architectures: item.arm64 ? ["amd64", "arm64"] : ["amd64"],
      privileged: item.privileged, updateable: item.updateable || Boolean(entry.updateable),
      port: entry.interface_port, default_user: entry.default_credentials?.username,
      default_passwd: entry.default_credentials?.password,
      script_created: entry.date_created, script_updated: entry.date_updated || entry.date_created,
      install_methods: [{type: "default", script: item.path, resources, config_path: method?.config_path || entry.config_path}],
      expand: {
        categories: categories.filter((category) => categoryIds.includes(category.id)),
        type: {type: item.type},
      },
    });
  }
  scripts.sort((a, b) => a.name.localeCompare(b.name));
  const types = [...new Set(scripts.map((entry) => entry.type))].map((type) => ({id: type, type}));
  return new Map([
    ["script_scripts", scripts],
    ["script_categories", categories],
    ["z_ref_script_types", types],
  ]);
}

const cache = join(process.env.STATE_DIRECTORY || ".", "current-catalog.json");
let collections;
try {
  collections = buildCollections(readJSON(cache));
} catch {
  collections = buildCollections(readJSON(new URL("./snapshot.json", import.meta.url)));
}

function refresh() {
  const reader = fileURLToPath(new URL("./index.py", import.meta.url));
  execFile("/usr/bin/python3", [reader], {timeout: 90000, maxBuffer: 8 * 1024 * 1024}, (error, stdout) => {
    try {
      if (error) throw error;
      const next = buildCollections(JSON.parse(stdout));
      writeFileSync(cache + ".tmp", stdout);
      renameSync(cache + ".tmp", cache);
      collections = next;
      console.log("Updated catalog:", collections.get("script_scripts").length);
    } catch (failure) {
      console.warn("Keeping previous catalog:", failure.message);
    }
  });
}

const server = createServer((req, res) => {
  const url = new URL(req.url, "http://localhost");
  const name = url.pathname.match(/^\/api\/collections\/(\w+)\/records$/)?.[1];
  let records = collections.get(name);
  if (!records || req.method !== "GET") return res.writeHead(404).end();
  const filter = url.searchParams.get("filter");
  if (filter) {
    const slug = filter.match(/^slug\s*=\s*['"]([^'"]+)['"]$/)?.[1];
    records = records.filter((entry) => entry.slug === slug);
  }
  const page = Math.max(1, Number(url.searchParams.get("page")) || 1);
  const perPage = Math.max(1, Number(url.searchParams.get("perPage")) || 30);
  const items = records.slice((page - 1) * perPage, page * perPage);
  res.writeHead(200, {"Content-Type": "application/json"});
  res.end(JSON.stringify({page, perPage, totalItems: records.length, totalPages: Math.ceil(records.length / perPage), items}));
});
server.listen(3198, "127.0.0.1", () => {
  console.log("Local catalog:", collections.get("script_scripts").length);
  refresh();
  setInterval(refresh, 6 * 60 * 60 * 1000);
});
