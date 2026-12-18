// Local PocketBase-compatible reader for the JSON snapshot shipped with PVE Scripts Local.
import { readFileSync, readdirSync } from "node:fs";
import { createServer } from "node:http";

const readJSON = (file) => JSON.parse(readFileSync(file, "utf8"));
const categories = readJSON(new URL("./metadata.json", import.meta.url)).categories
  .map((category) => ({ ...category, id: String(category.id) }));
const scripts = [];
for (const file of readdirSync("scripts/json")) {
  if (!file.endsWith(".json")) continue;
  const entry = readJSON("scripts/json/" + file);
  if (!entry.slug || !entry.name || !entry.type) continue;
  const categoryIds = (entry.categories || []).map(String);
  scripts.push({
    ...entry,
    id: entry.slug,
    platforms: ["pve"],
    architectures: entry.architectures || ["amd64"],
    port: entry.interface_port,
    default_user: entry.default_credentials?.username,
    default_passwd: entry.default_credentials?.password,
    script_created: entry.date_created,
    script_updated: entry.date_updated || entry.date_created,
    expand: {
      categories: categories.filter((category) => categoryIds.includes(category.id)),
      type: {type: entry.type},
    },
  });
}
scripts.sort((a, b) => a.name.localeCompare(b.name));
const types = [...new Set(scripts.map((entry) => entry.type))].map((type) => ({id: type, type}));
const collections = new Map([
  ["script_scripts", scripts],
  ["script_categories", categories],
  ["z_ref_script_types", types],
]);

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
server.listen(3198, "127.0.0.1", () => console.log("Local catalog:", scripts.length));
