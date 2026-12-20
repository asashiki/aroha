import { readFileSync, readdirSync, writeFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { Script } from "node:vm";
import assert from "node:assert/strict";

const root = new URL("../modules/", import.meta.url);
const ids = new Set();
const plugins = readdirSync(root, { withFileTypes: true })
  .filter(f => f.isDirectory() && f.name.endsWith(".arohaplugin"))
  .map(f => f.name).sort().map(dir => {
    assert.match(dir, /^[a-z0-9][a-z0-9_-]{0,94}\.arohaplugin$/);
    const folder = new URL(dir + "/", root);
    const manifest = JSON.parse(readFileSync(new URL("manifest.json", folder), "utf8"));
    assert.match(manifest.id, /^[a-z][a-z0-9_-]*(\.[a-z0-9_-]+)+$/);
    assert(!ids.has(manifest.id), "Duplicate plugin id: " + manifest.id);
    ids.add(manifest.id);
    assert.match(manifest.version, /^\d{1,8}(\.\d{1,8}){0,3}$/);
    assert(manifest.kind === "script" && manifest.apiVersion === 1 && Array.isArray(manifest.config));
    const data = readFileSync(new URL("main.js", folder));
    assert(data.length > 0 && data.length <= 1048576);
    new Script(data.toString("utf8"), { filename: dir + "/main.js" }); // Parse only.
    return { manifest, path: "modules/" + dir, sha256: createHash("sha256").update(data).digest("hex") };
  });
function publish(name, entries) {
  const json = JSON.stringify({ schema: 1, plugins: entries }, null, 2) + "\n";
  assert(entries.length <= 200 && Buffer.byteLength(json) <= 524288);
  const file = new URL(name, root);
  if (process.argv.includes("--check")) assert.equal(readFileSync(file, "utf8"), json, "Run node Tools/build-catalog.mjs");
  else writeFileSync(file, json);
}

publish("catalog-v2.json", plugins);
// 2.0.4–2.0.5 already register AniSkip in the app and cannot install filter packs.
const legacy = new Set(["settings", "fetch", "playback", "menu", "overlay.text", "tracks", "markers", "mpv"]);
publish("catalog.json", plugins.filter(({ manifest }) =>
  manifest.id !== "aroha.aniskip" && (manifest.requires ?? []).every(key => legacy.has(key))));
console.log(plugins.length + " modules");
