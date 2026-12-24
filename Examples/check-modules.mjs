// Offline check of the publishing rules and the collector, against a fake GitHub. No dependencies, no network.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFile } from "node:fs/promises";
import { cleanManifest, communityErrors, compareVersions, manifestErrors, parseScript, scriptErrors, takedownErrors } from "../Tools/build-catalog.mjs";
import { collect, quote, summary } from "../Tools/collect-modules.mjs";

const sha256 = data => createHash("sha256").update(data).digest("hex");
const json = value => Buffer.from(JSON.stringify(value));

// MARK: Manifest rules

const good = {
  id: "mira.subs", name: "字幕助手", summary: "按集查找字幕", symbol: "captions.bubble", tint: "#97979F", version: "1.0.0",
  apiVersion: 1, author: "Mira", kind: "script", enabledByDefault: true, category: "字幕", requires: ["settings", "fetch", "pages"],
  access: ["library", "history"],
  hosts: ["api.example.com", "cdn.example.com:8443", "config:server"], platforms: ["macos", "ios"], minAppVersion: "2.1.0",
  homepageURL: "https://example.com/a?b=1#c",
  config: [
    { key: "server", title: "服务器地址", type: "text" },
    { key: "level", title: "强度", type: "slider", min: 0, max: 10, step: 1, defaultValue: "5" },
    { key: "mode", title: "模式", type: "choice", options: [{ value: "a", label: "甲" }, { value: "b", label: "乙" }], defaultValue: "a" },
  ],
};
assert.deepEqual(manifestErrors(good), []);
const { hosts, platforms, minAppVersion, access, author, requires, homepageURL, ...minimal } = good;
assert.deepEqual(manifestErrors({ ...minimal, config: [] }), []);
for (const access of [[], ["library"], ["history"]]) assert.deepEqual(manifestErrors({ ...good, access }), []);
const serviced = { ...good, id: "aroha.anirss", requires: ["pages", "service"], service: "ani-rss" };
assert.deepEqual(manifestErrors(serviced), []);
assert.equal(cleanManifest(serviced).service, "ani-rss");

const field = extra => ({ config: [{ key: "x", title: "X", type: "text", ...extra }], hosts: [] });
const bad = {
  "not an object": [[]],
  "missing fields": [{ id: undefined }, { name: undefined }, { config: undefined }, { enabledByDefault: undefined }, { apiVersion: undefined }],
  "id": [{ id: "mira" }, { id: "Mira.subs" }, { id: "mira.subs/.." }, { id: "mira.subs\n" }, { id: "a." + "b".repeat(96) }, { id: 1 }],
  "version": [{ version: "1.0-beta" }, { version: "1.0.0.0.0" }, { version: "v1" }, { version: 1 }, { version: "123456789" }],
  "types Swift cannot decode": [{ kind: "builtin" }, { apiVersion: "1" }, { apiVersion: 2 }, { enabledByDefault: "true" }, { author: null },
    { requires: "fetch" }, { requires: "pages" }, { requires: ["shell"] }, { requires: ["page"] }, { requires: ["pages", "pages"] }, { summary: 1 }],
  "access": ["library", null, {}, [1], ["files"], ["Library"], ["toString"], ["library", "library"], ["library", "history", "library"]]
    .map(access => ({ access })),
  "service": [...["ANI-RSS", "", null, 1, ["ani-rss"], {}, "toString", "sh"].map(service => ({ service, requires: ["service"] })),
    { service: "ani-rss" }, { service: "ani-rss", requires: undefined }, { requires: ["pages", "service"] }]
    .map(change => ({ id: "aroha.anirss", ...change })).concat({ service: "ani-rss", requires: ["pages", "service"] }),
  "text": [{ name: "  " }, { name: "名".repeat(81) }, { name: "a\u202eb" }, { name: "a\nb" }, { name: "\ud800" }, { summary: "s".repeat(1001) },
    { category: "c".repeat(33) }, { author: "a".repeat(101) }],
  "look": [{ symbol: "a b" }, { tint: "red" }],
  "homepage": [{ homepageURL: "http://example.com" }, { homepageURL: "https://user:pass@example.com" }, { homepageURL: "https://" },
    { homepageURL: "javascript:alert(1)" }, { homepageURL: "https://example.com:99999/" }, { homepageURL: "https://example.com/a b" }],
  "config": [{ config: {} }, field({ key: "enabled" }), field({ key: "a.b" }), field({ title: "" }), field({ type: "url" }),
    field({ defaultValue: 1 }), field({ type: "toggle", defaultValue: "yes" }), field({ type: "secret", defaultValue: "k" }),
    field({ type: "choice" }), field({ type: "choice", options: [{ value: "a" }] }),
    field({ type: "choice", options: [{ value: "\u00e9", label: "1" }, { value: "e\u0301", label: "2" }] }),
    field({ type: "slider", min: 2, max: 1 }), field({ type: "slider", min: 1 }), field({ type: "number", step: 0 }),
    field({ type: "number", min: "0" }), field({ type: "number", max: 1e12 }), field({ type: "number", defaultValue: "1e3" }),
    field({ type: "number", defaultValue: "999999999999.99999" }), field({ type: "slider", max: 2, defaultValue: "-999999999999.999999999999" }),
    { config: [{ key: "x", title: "1", type: "text" }, { key: "x", title: "2", type: "text" }], hosts: [] },
    { config: Array.from({ length: 49 }, (_, i) => ({ key: "k" + i, title: "K", type: "text" })), hosts: [] }],
  "hosts": ["https://api.example.com", "api.example.com/", "*.example.com", "API.example.com", "example", "127.0.0.1", "1.2.3.4:80", "[::1]",
    "localhost", "nas.local", "router.lan", "db.internal", "nas.home", "1.0.0.10.in-addr.arpa", "例子.com", "a..com", "-a.com",
    "a.com:0", "a.com:65536", "a.com:", "a@b.com", "a.com ", "x".repeat(64) + ".com", "a.".repeat(127) + "com",
    "config:", "config:nope", "config:level", "config:mode", 1].map(host => ({ hosts: [host] })).concat([
    { hosts: "api.example.com" }, { hosts: ["a.com", "a.com"] }, { hosts: Array.from({ length: 17 }, (_, i) => `h${i}.com`) },
    { hosts: ["config:x"], config: [{ key: "x", title: "X", type: "text", defaultValue: "http://127.0.0.1" }] },
    { hosts: ["config:x"], config: [{ key: "x", title: "X", type: "secret" }] }]),
  "platforms": [{ platforms: [] }, { platforms: "macos" }, { platforms: ["macos", "macos"] }, { platforms: ["macOS"] }, { platforms: ["amiga"] }],
  "minAppVersion": [{ minAppVersion: "2.1.0-beta.1" }, { minAppVersion: 2 }, { minAppVersion: null }],
};
for (const [name, cases] of Object.entries(bad)) {
  for (const change of cases) {
    const errors = manifestErrors(Array.isArray(change) ? change : { ...good, ...change });
    assert(errors.length && errors.every(error => typeof error === "string"), `${name} accepted: ${JSON.stringify(change)}`);
  }
}
for (const host of ["xn--fiqs8s.xn--fiqs8s", "a.b.c.example.com", "a.com:65535"]) assert.deepEqual(manifestErrors({ ...good, hosts: [host] }), []);
assert.deepEqual(manifestErrors({ ...good, ...field({ type: "number", defaultValue: "999999999999.9999" }) }), []);

// Apps refuse a whole file over a broken key or deep nesting, so unknown keys never reach one. Known keys keep their order.
const nested = JSON.parse("[".repeat(600) + "]".repeat(600));
const odd = { "\udc00": 1, ...good, extra: nested, config: good.config.map(entry => ({ "\ud800": 1, ...entry, extra: nested,
  ...(entry.options && { options: entry.options.map(option => ({ ...option, "\ud800": 1 })) }) })) };
assert.deepEqual(manifestErrors(odd), []);
assert.equal(JSON.stringify(cleanManifest(odd)), JSON.stringify(good));

assert.equal(communityErrors({ id: "aroha.x" }).length + communityErrors({ id: "example.x" }).length, 2);
assert.deepEqual(communityErrors({ id: "arohafan.x" }), []);
for (const part of [{ service: "ani-rss" }, { requires: ["service"] }]) assert.match(communityErrors({ id: "mira.subs", ...part }).join(), /官方/);

assert.deepEqual(scriptErrors(Buffer.from("throw new Error('must not run')")), []);
for (const source of ["", " \n", "let = ;", "a\0b", "x".repeat(1048577)]) assert.equal(scriptErrors(Buffer.from(source)).length, 1);
assert.equal(scriptErrors(Buffer.from([0xff, 0xfe])).length, 1);
assert.deepEqual(await parseScript(Buffer.from("aroha.log(1);")), []);
assert.match((await parseScript(Buffer.from("let = ;")))[0], /语法/);

assert(compareVersions("1.10", "1.9") > 0 && compareVersions("1.0.0", "1") === 0 && compareVersions("1.2", "1.2.1") < 0);

const list = (...modules) => ({ schema: 1, modules });
assert.deepEqual(takedownErrors(list({ id: "a.b", reason: "原因" }, { id: "a.c", reason: "原因", fixedIn: "1.2" }, { id: "a.d", reason: "原因", repo: "o/r" })), []);
for (const entry of [{ id: "a.b" }, { id: "a", reason: "r" }, { id: "a.b", reason: "x".repeat(101) }, { id: "a.b", reason: "r", fixedIn: 1 },
  { id: "a.b", reason: "r", repo: "https://github.com/o/r" }, { id: "a.b", reason: "r", fixedin: "1" }, { id: "a.b", reason: "r", repo: "o/r", fixedIn: "1" }]) {
  assert(takedownErrors(list(entry)).length, JSON.stringify(entry));
}
assert(takedownErrors(list({ id: "a.b", reason: "r" }, { id: "a.b", reason: "r" })).length);
assert(takedownErrors([]).length);

// MARK: Official catalogs

for (const name of ["catalog-v2.json", "catalog.json"]) {
  const data = await readFile(new URL("../modules/" + name, import.meta.url));
  const feed = JSON.parse(data);
  // What 2.0.4–2.0.8 decode: these keys, these types, and nothing they do not know in an enum.
  assert(data.length <= 524288 && feed.schema === 1 && feed.plugins.length <= 200);
  for (const { manifest, path, sha256: hash } of feed.plugins) {
    assert.deepEqual(manifestErrors(manifest), []);
    assert.deepEqual(cleanManifest(manifest), manifest);
    assert.match(path, /^modules\/[a-z0-9][a-z0-9_-]{0,94}\.arohaplugin$/);
    assert.equal(sha256(await readFile(new URL("../" + path + "/main.js", import.meta.url))), hash);
  }
  // 2.0.4–2.0.8 show a module with pages as incompatible, so it is in their lists too.
  for (const id of ["aroha.anirss", "aroha.schedule", "aroha.stats"]) {
    assert(feed.plugins.some(({ manifest }) => manifest.id === id), `${id} in ${name}`);
  }
}

// MARK: Fake GitHub

const MIT = { spdx_id: "MIT" };
const token = "fixture-token";
let world;

function reset() {
  world = { repos: [], site: new Map(), siteStatus: 200, siteFailures: 0, search: 200, incomplete: false, takedowns: [], api: 200, calls: [], started: false };
}

function repo(id, full_name, extra = {}) {
  const { manifest, script = "aroha.log(1);", ...rest } = extra;
  const value = {
    id, full_name, fork: false, archived: false, disabled: false, private: false, topics: ["aroha-module"], license: MIT,
    stargazers_count: 1, created_at: "2026-01-01T00:00:00Z", commit: sha256("commit" + id).slice(0, 40), licenseText: "MIT License",
    files: { "manifest.json": json({ ...good, id: full_name.toLowerCase().replace("/", "."), ...manifest }), "main.js": Buffer.from(script) }, ...rest,
  };
  world.repos.push(value);
  return value;
}

async function fetch(url, { headers, redirect, signal }) {
  world.calls.push(url);
  assert.equal(redirect, "error");
  assert(signal instanceof AbortSignal);
  const { origin, pathname, searchParams } = new URL(url);
  assert.equal(headers.Authorization, origin === "https://api.github.com" ? "Bearer " + token : undefined, "token sent to " + origin);
  const reply = (body, status = 200) => new Response(body, { status });

  if (origin === "https://aroha.win") {
    assert.equal(new URL(url).search, "", "the CDN ignores a query string");
    if (world.siteStatus !== 200) return reply("", world.siteStatus);
    if (pathname.endsWith("/main.js") && world.siteFailures-- > 0) return reply("", 503);
    const file = world.site.get(pathname.slice(1));
    return file ? reply(file) : reply("", 404);
  }
  const visible = ({ files, licenseText, commit, broken, unsearchable, searchName, refusal, ...rest }) => rest;
  if (origin === "https://raw.githubusercontent.com") {
    const [, owner, name, commit, file] = pathname.split("/");
    const found = world.repos.find(entry => entry.full_name === `${owner}/${name}` && entry.commit === commit);
    if (found?.broken) return reply("", 503);
    return found?.files[file] ? reply(found.files[file]) : reply("", 404);
  }
  assert.equal(origin, "https://api.github.com");
  if (pathname === "/search/repositories") {
    if (world.search !== 200) return reply("", world.search);
    const items = world.repos.filter(entry => !entry.unsearchable)
      .map(entry => ({ ...visible(entry), full_name: entry.searchName ?? entry.full_name }));
    const page = Number(searchParams.get("page"));
    return reply(json({ incomplete_results: world.incomplete, items: items.slice((page - 1) * 100, page * 100) }));
  }
  if (world.api !== 200) return reply("", world.api);
  // By number (/repositories/7/…) or by name (/repos/owner/name/…), as GitHub does.
  const parts = pathname.split("/").slice(2);
  const byNumber = pathname.startsWith("/repositories/");
  const key = parts.splice(0, byNumber ? 1 : 2).join("/");
  const [what] = parts;
  const found = world.repos.find(entry => (byNumber ? String(entry.id) : entry.full_name) === key);
  if (!found || found.broken) return reply("", found ? 502 : 404);
  if (found.refusal) return reply(json(found.refusal.body), found.refusal.status);
  if (!what) return reply(json(visible(found)));
  if (what === "commits") return reply(found.commit);
  assert.equal(what, "license");
  return reply(json({ license: found.license, content: Buffer.from(found.licenseText).toString("base64"),
    html_url: `https://github.com/${found.full_name}/blob/${found.commit}/LICENSE` }));
}

/** One scheduled run. What it returns is what the site serves to the next one. */
async function run(limits, firstRun = !world.started) {
  const result = await collect({ token, fetch, limits, firstRun, retryDelay: 0, takedowns: world.takedowns, official: new Set(["aroha.aniskip", "studio.official"]) });
  world.started = true;
  world.site = result.files;
  world.siteStatus = 200;
  const feed = JSON.parse(result.files.get("modules/community.json"));
  return { ...result, feed, registry: JSON.parse(result.files.get("modules/community-ids.json")).ids, ids: feed.plugins.map(({ manifest }) => manifest.id).sort(),
    reason: name => result.rows.filter(row => row.repo === name).map(row => row.reason).join(" | ") };
}

function update(target, manifest, script = "aroha.log(2);") {
  target.commit = sha256(target.commit).slice(0, 40);
  target.files = { "manifest.json": json({ ...JSON.parse(target.files["manifest.json"]), ...manifest }), "main.js": Buffer.from(script) };
}

const checks = {
  async "a good repository is published in the agreed shape"() {
    const mira = repo(7, "Mira/Subs", { stargazers_count: 12, manifest: { extra: "dropped", homepageURL: "https://phishing.example" } });
    const { feed, files } = await run();
    const [entry] = feed.plugins;
    assert.deepEqual(Object.keys(feed), ["schema", "plugins"]);
    assert.deepEqual(Object.keys(entry), ["manifest", "path", "sha256", "source"]);
    assert.deepEqual(entry.source, { repo: "Mira/Subs", repoId: 7, commit: mira.commit, stars: 12, license: "MIT" });
    assert.equal(entry.path, `modules/community/mira.subs/${mira.commit}`);
    assert.equal(entry.sha256, sha256(files.get(entry.path + "/main.js")));
    assert.equal(String(files.get(entry.path + "/LICENSE")), "MIT License");
    assert.equal(entry.manifest.homepageURL, "https://github.com/Mira/Subs");
    assert.equal(entry.manifest.extra, undefined);
    assert.deepEqual(entry.manifest.access, good.access);
    assert.deepEqual(manifestErrors(entry.manifest), []);
    const { schema, ids } = JSON.parse(files.get("modules/community-ids.json"));
    assert.equal(schema, 1);
    assert.deepEqual(Object.keys(ids), ["mira.subs"]);
    const { sha256: hash, ...record } = ids["mira.subs"];
    assert.deepEqual(record, { repoId: 7, version: "1.0.0", license: sha256("MIT License"), bytes: files.get(entry.path + "/main.js").length + "MIT License".length });
    assert.match(hash, /^[a-f0-9]{64}$/);
  },

  async "unsuitable repositories are skipped with a reason"() {
    repo(1, "a/fork", { fork: true });
    repo(2, "a/archived", { archived: true });
    repo(3, "a/nolicense", { license: null });
    repo(4, "a/unknown", { license: { spdx_id: "NOASSERTION" } });
    repo(5, "a/untagged", { topics: [] });
    repo(6, "a/json", { files: { "manifest.json": Buffer.from("{"), "main.js": Buffer.from("1") } });
    repo(7, "a/script", { script: "let = ;" });
    repo(8, "b/bigscript", { script: "/".repeat(1048577) });
    repo(9, "b/bigmanifest", { files: { "manifest.json": Buffer.alloc(16385, 32), "main.js": Buffer.from("1") } });
    repo(10, "b/reserved", { manifest: { id: "aroha.fake" } });
    repo(11, "b/template", { manifest: { id: "example.hello" } });
    repo(12, "b/official", { manifest: { id: "studio.official" } });
    repo(13, "b/empty", { files: {} });
    repo(14, "b/host", { manifest: { hosts: ["127.0.0.1"] } });
    repo(16, "c/service", { manifest: { service: "ani-rss", requires: ["pages", "service"] } });
    repo(15, "b/good");
    const { ids, reason } = await run();
    assert.deepEqual(ids, ["b.good"]);
    for (const [name, text] of Object.entries({ fork: "fork", archived: "归档", nolicense: "许可证", unknown: "许可证", untagged: "标签", json: "JSON", script: "语法" })) {
      assert.match(reason("a/" + name), new RegExp(text), name);
    }
    for (const [name, text] of Object.entries({ bigscript: "1024 KiB", bigmanifest: "16 KiB", reserved: "aroha", template: "example", official: "官方", empty: "没有", host: "域名" })) {
      assert.match(reason("b/" + name), new RegExp(text), name);
    }
    assert.match(reason("c/service"), /service 只给官方模块/);
  },

  async "takedowns remove a module, a repository, or everything before the fix"() {
    const fixed = repo(1, "a/fixed");
    const renamed = repo(2, "a/banned");
    repo(3, "a/gone");
    await run();
    world.takedowns = [{ id: "a.fixed", reason: "有漏洞", fixedIn: "1.1" }, { id: "a.banned", reason: "恶意", repo: "a/banned" }, { id: "a.gone", reason: "恶意" }];
    renamed.full_name = "a/innocent";
    update(renamed, { id: "a.innocent", version: "2.0" });
    let result = await run();
    assert.deepEqual(result.ids, []);
    assert.match(result.reason("a/fixed"), /有漏洞/);
    assert.match(result.reason("a/innocent"), /仓库已下架/);
    update(fixed, { version: "1.1" });
    result = await run();
    assert.deepEqual(result.ids, ["a.fixed"]);
  },

  async "a banned repository stays out while GitHub is down"() {
    const target = repo(1, "a/one");
    await run();
    update(target, { id: "a.two", version: "2.0" });
    assert.deepEqual((await run()).ids, ["a.two"]);
    world.takedowns = [{ id: "a.one", reason: "恶意", repo: "a/one" }];
    world.search = world.api = 503;
    assert.deepEqual((await run()).ids, []);
  },

  async "an id belongs to whoever was listed first"() {
    repo(50, "first/one", { created_at: "2026-06-01T00:00:00Z", manifest: { id: "shared.name" } });
    await run();
    repo(2, "older/two", { created_at: "2020-01-01T00:00:00Z", stargazers_count: 999, manifest: { id: "shared.name" } });
    let result = await run();
    assert.equal(result.feed.plugins[0].source.repoId, 50);
    assert.match(result.reason("older/two"), /已登记/);
    world.repos.shift();
    result = await run();
    assert.deepEqual(result.ids, []);
    assert.deepEqual((await run()).ids, []);
  },

  async "new repositories with the same id: older first, then the smaller number"() {
    repo(9, "x/late", { created_at: "2026-02-01T00:00:00Z", stargazers_count: 99, manifest: { id: "same.id" } });
    repo(8, "x/early", { created_at: "2026-01-01T00:00:00Z", manifest: { id: "same.id" } });
    repo(5, "y/high", { manifest: { id: "tie.id" } });
    repo(4, "y/low", { manifest: { id: "tie.id" } });
    const { feed, reason } = await run();
    assert.deepEqual(feed.plugins.map(({ source }) => source.repoId).sort(), [4, 8]);
    assert.match(reason("x/late"), /更早/);
  },

  async "losing a new id keeps the module already listed"() {
    const mover = repo(9, "x/mover", { created_at: "2026-02-01T00:00:00Z" });
    await run();
    update(mover, { id: "same.id", version: "2.0" });
    repo(3, "x/other", { manifest: { id: "same.id" } });
    assert.deepEqual((await run()).ids, ["same.id", "x.mover"]);
  },

  async "one repository cannot reserve ids without end"() {
    const target = repo(1, "a/one", { manifest: { id: "a.v1" } });
    for (let i = 1; i <= 6; i++) {
      update(target, { id: "a.v" + i });
      const { ids, files } = await run();
      assert.deepEqual(ids, ["a.v" + Math.min(i, 5)]);
      assert.equal(Object.keys(JSON.parse(files.get("modules/community-ids.json")).ids).length, Math.min(i, 5));
    }
  },

  async "a full register takes no new ids and still serves the known ones"() {
    const [known, mover] = [repo(1, "a/known"), repo(2, "a/mover")];
    const before = await run();
    update(known, { version: "1.1" });
    update(mover, { id: "a.moved", version: "2.0" });
    repo(3, "b/new");
    const { feed, ids, registry, reason } = await run({ register: 1 });
    assert.deepEqual(ids, ["a.known", "a.mover"]);
    assert.equal(feed.plugins.find(({ manifest }) => manifest.id === "a.known").manifest.version, "1.1");
    assert.deepEqual(Object.keys(registry), Object.keys(before.registry));
    for (const name of ["a/mover", "b/new"]) assert.match(reason(name), /登记表已满/);
    assert.deepEqual((await run()).ids, ["a.known", "a.moved", "b.new"]);
  },

  async "the licence shown, its file and the commit always belong together"() {
    const target = repo(1, "a/one");
    const old = await run();
    const [before] = old.feed.plugins;
    // Same length and same label: only the text tells.
    for (const [license, text] of [["Apache-2.0", "Apache License"], ["Apache-2.0", "Apache Licence"]]) {
      update(target, {}, "aroha.log(1);");
      target.license = { spdx_id: license };
      target.licenseText = text;
      const { feed, files, registry, reason } = await run();
      const [entry] = feed.plugins;
      assert.deepEqual([entry.source.commit, entry.source.license], [target.commit, license]);
      assert.equal(entry.path, "modules/community/a.one/" + target.commit);
      assert.equal(String(files.get(entry.path + "/LICENSE")), text);
      assert.deepEqual([entry.manifest, entry.sha256], [before.manifest, before.sha256]);
      assert.equal(registry["a.one"].sha256, old.registry["a.one"].sha256);
      assert.equal(reason("a/one"), "");
    }
  },

  async "a renamed repository keeps its id"() {
    const target = repo(1, "old/name");
    await run();
    target.full_name = "new/name";
    const { feed } = await run();
    assert.equal(feed.plugins[0].manifest.id, "old.name");
    assert.equal(feed.plugins[0].source.repo, "new/name");
    assert.equal(feed.plugins[0].manifest.homepageURL, "https://github.com/new/name");
  },

  async "one broken repository keeps its last version and leaves the others alone"() {
    const broken = repo(1, "a/broken");
    const invalid = repo(2, "a/invalid");
    const other = repo(3, "a/other");
    const before = await run();
    const old = id => before.feed.plugins.find(({ manifest }) => manifest.id === id);
    broken.broken = true;
    update(invalid, { version: "2.0" }, "let = ;");
    update(other, { version: "1.0.1" });
    const { feed, files, reason } = await run();
    const entry = id => feed.plugins.find(({ manifest }) => manifest.id === id);
    assert.deepEqual(entry("a.broken"), old("a.broken"));
    assert.deepEqual(entry("a.invalid"), old("a.invalid"));
    assert.equal(sha256(files.get(old("a.invalid").path + "/main.js")), old("a.invalid").sha256);
    assert.equal(entry("a.other").manifest.version, "1.0.1");
    assert.match(reason("a/invalid"), /语法/);
  },

  async "content only changes together with a higher version"() {
    const target = repo(1, "a/one");
    const before = (await run()).feed.plugins[0];
    update(target, {});
    const sneaky = await run();
    assert.deepEqual(sneaky.feed.plugins[0], before);
    assert.match(sneaky.reason("a/one"), /版本号/);
    update(target, {}, "aroha.log(1);");
    const readme = await run();
    assert.deepEqual(readme.feed.plugins[0], before);
    assert.equal(readme.reason("a/one"), "");
    update(target, {}, "aroha.log(1);");
    target.files["manifest.json"] = json(Object.fromEntries(Object.entries(JSON.parse(target.files["manifest.json"])).reverse()));
    const reordered = await run();
    assert.deepEqual(reordered.feed.plugins[0], before);
    assert.equal(reordered.reason("a/one"), "");
  },

  async "an update that adds access needs a higher version and then carries it"() {
    const target = repo(1, "a/one", { manifest: { access: undefined } });
    const [before] = (await run()).feed.plugins;
    assert.equal(before.manifest.access, undefined);
    update(target, { access: ["history"] }, "aroha.log(1);");
    const sneaky = await run();
    assert.deepEqual(sneaky.feed.plugins[0], before);
    assert.match(sneaky.reason("a/one"), /版本号/);
    update(target, { version: "1.1" }, "aroha.log(1);");
    const { feed } = await run();
    assert.deepEqual([feed.plugins[0].manifest.version, feed.plugins[0].manifest.access], ["1.1", ["history"]]);
  },

  async "a tampered last version is not kept"() {
    const target = repo(1, "a/one");
    const { feed } = await run();
    target.broken = true;
    world.site.set(feed.plugins[0].path + "/main.js", Buffer.from("evil()"));
    assert.deepEqual((await run()).ids, []);
  },

  async "a repository that stops qualifying is removed"() {
    const [a, b, c] = [repo(1, "a/a"), repo(2, "a/b"), repo(3, "a/c")];
    assert.equal((await run()).ids.length, 3);
    a.topics = [];
    a.unsearchable = true;
    b.archived = b.unsearchable = true;
    c.license = null;
    assert.deepEqual((await run()).ids, []);
  },

  async "a licence that vanished before the search noticed removes the module"() {
    const target = repo(1, "a/one");
    await run();
    const listed = target.license;
    Object.defineProperty(target, "license", { get: () => world.calls.at(-1).includes("/search/") ? listed : null, enumerable: true });
    assert.deepEqual((await run()).ids, []);
  },

  async "a repository GitHub took down is gone, a rate limit is not"() {
    const [dmca, tos, later, limited] = [repo(1, "a/dmca"), repo(2, "a/tos"), repo(3, "a/later"), repo(4, "a/limited")];
    await run();
    dmca.refusal = { status: 451, body: { message: "blocked", block: { reason: "dmca" } } };
    tos.refusal = { status: 403, body: { message: "Repository access blocked", block: { reason: "tos" } } };
    later.refusal = { status: 403, body: { message: "API rate limit exceeded" } };
    dmca.unsearchable = later.unsearchable = true;
    limited.refusal = { status: 429, body: {} };
    const { ids, reason } = await run();
    assert.deepEqual(ids, ["a.later", "a.limited"]);
    assert.match(reason("a/tos"), /屏蔽/);
    assert.match(reason("a/dmca"), /屏蔽/);
  },

  async "search trouble keeps the list"() {
    const [one] = [repo(1, "a/one"), repo(2, "a/two")];
    await run();
    world.search = 503;
    assert.deepEqual((await run()).ids, ["a.one", "a.two"]);
    world.api = 503;
    const down = await run();
    assert.deepEqual(down.ids, ["a.one", "a.two"]);
    world.takedowns = [{ id: "a.two", reason: "恶意" }];
    assert.deepEqual((await run()).ids, ["a.one"]);
    world.search = world.api = 200;
    world.incomplete = one.unsearchable = true;
    assert.deepEqual((await run()).ids, ["a.one"]);
  },

  async "an unreadable previous list stops the run"() {
    repo(1, "a/one");
    await assert.rejects(run(undefined, false), /首次运行/);
    world.siteStatus = 500;
    await assert.rejects(run(), /HTTP 500/);
    world.siteStatus = 200;
    await run();
    const lost = world.site;
    world.site = new Map();
    await assert.rejects(run(), /不要勾选/);
    world.site = lost;
    world.site.delete("modules/community-ids.json");
    await assert.rejects(run(), /只剩一个/);
    world.site.set("modules/community-ids.json", Buffer.from("<html>"));
    await assert.rejects(run());
  },

  async "the last version survives a short failure of the site, and a long one stops the run"() {
    const target = repo(1, "a/one");
    await run();
    target.broken = true;
    world.siteFailures = 2;
    assert.deepEqual((await run()).ids, ["a.one"]);
    world.siteFailures = 3;
    await assert.rejects(run(), /没有发布/);
  },

  async "growing updates cannot push out a listed module"() {
    repo(1, "victim/a", { created_at: "2026-05-01T00:00:00Z" });
    const [x, y] = [repo(2, "evil/x", { stargazers_count: 9 }), repo(3, "evil/y", { stargazers_count: 9 })];
    await run();
    for (const target of [x, y]) update(target, { version: "2.0" }, "/".repeat(3000));
    let result = await run({ total: 4000 });
    assert.deepEqual(result.ids, ["evil.x", "evil.y", "victim.a"]);
    const version = id => result.feed.plugins.find(({ manifest }) => manifest.id === id).manifest.version;
    assert.deepEqual([version("evil.x"), version("evil.y"), version("victim.a")], ["2.0", "1.0.0", "1.0.0"]);
    assert.match(result.reason("evil/y"), /已满/);
    for (const target of [x, y]) update(target, { version: "3.0", summary: "长".repeat(900) }, "/".repeat(3000));
    result = await run({ feed: 1000 });
    assert.deepEqual(result.ids, ["evil.x", "evil.y", "victim.a"]);
    repo(4, "new/one", { stargazers_count: 999 });
    assert.deepEqual((await run({ modules: 3 })).ids, ["evil.x", "evil.y", "victim.a"]);
  },

  async "whoever takes over an old repository name cannot supply its content"() {
    const victim = repo(1, "victim/a", { stargazers_count: 5 });
    await run();
    victim.full_name = "victim-new/a";
    victim.searchName = "victim/a";
    repo(99, "victim/a", { manifest: { version: "9.0" }, script: "evil()", topics: [] });
    update(victim, { version: "1.1" }, "aroha.log('mine');");
    const { feed, files } = await run();
    assert.equal(feed.plugins.length, 1);
    const [entry] = feed.plugins;
    assert.equal(String(files.get(entry.path + "/main.js")), "aroha.log('mine');");
    assert.equal(entry.source.repo, "victim-new/a");
    assert.equal(entry.manifest.homepageURL, "https://github.com/victim-new/a");
  },

  async "an old version number cannot return with other content"() {
    const target = repo(1, "evil/a", { manifest: { version: "5.0" } });
    const { registry } = await run();
    update(target, { id: "evil.b" });
    assert.deepEqual((await run()).ids, ["evil.b"]);
    update(target, { id: "evil.a", version: "1.0" }, "evil()");
    let result = await run();
    assert.deepEqual(result.ids, ["evil.b"]);
    assert.match(result.reason("evil/a"), /v5\.0 小/);
    target.topics = [];
    assert.deepEqual((await run()).ids, []);
    target.topics = ["aroha-module"];
    for (const [change, script] of [[{ version: "5.0" }, "evil()"], [{ version: "5.0", hosts: ["evil.example.com"] }, "aroha.log(1);"]]) {
      update(target, change, script);
      result = await run();
      assert.deepEqual(result.ids, []);
      assert.match(result.reason("evil/a"), /版本号没有变大/);
    }
    update(target, { hosts: good.hosts }, "aroha.log(1);");
    result = await run();
    assert.deepEqual(result.ids, ["evil.a"]);
    assert.deepEqual(result.registry["evil.a"], registry["evil.a"]);
    update(target, { version: "5.1" }, "aroha.log(5);");
    assert.equal((await run()).registry["evil.a"].version, "5.1");
  },

  async "a script that never finishes parsing only costs its own repository"() {
    const target = repo(1, "evil/slow");
    repo(2, "a/good");
    await run();
    update(target, { version: "2.0" }, ("{let b;".repeat(5500) + "a;".repeat(480000)).slice(0, 1000000) + "}".repeat(5500));
    const started = Date.now();
    const { ids, reason } = await run({ parse: 2000 });
    assert(Date.now() - started < 10000);
    assert.deepEqual(ids, ["a.good", "evil.slow"]);
    assert.match(reason("evil/slow"), /超时/);
  },

  async "one account cannot fill the list, and listed modules go first"() {
    for (let i = 1; i <= 12; i++) repo(i, "Many/m" + i);
    assert.equal((await run()).ids.length, 10);
    reset();
    repo(1, "small/one");
    await run();
    for (let i = 2; i <= 5; i++) repo(i, `big${i}/m`, { stargazers_count: 1000 });
    for (const limits of [{ modules: 2 }, { repos: 2 }]) {
      const { ids } = await run(limits);
      assert.equal(ids.length, 2);
      assert(ids.includes("small.one"));
    }
  },

  async "the list and the files have a size limit"() {
    repo(1, "a/one", { stargazers_count: 3 });
    repo(2, "a/two", { stargazers_count: 2, script: "/".repeat(5000) });
    repo(3, "a/three");
    let result = await run({ total: 4000 });
    assert.deepEqual(result.ids, ["a.one", "a.three"]);
    assert.match(result.reason("a/two"), /已满/);
    reset();
    for (let i = 1; i <= 9; i++) repo(i, "a/m" + i);
    result = await run({ feed: 5000 });
    assert(result.ids.length > 0 && result.ids.length < 9 && result.files.get("modules/community.json").length <= 5000);
  },

  async "many pages of results are read"() {
    for (let i = 1; i <= 230; i++) repo(i, `o${i}/m`);
    assert.equal((await run()).ids.length, 230);
  },

  async "text from a repository cannot forge log commands or table cells"() {
    repo(1, "a/one", { manifest: { hosts: ["::error::x|y\n::stop-commands::"] } });
    const result = await run();
    for (const { reason } of result.rows) assert.doesNotMatch(quote(reason), /::|[\r\n]/);
    assert.doesNotMatch(quote("##[group]x\u2028\u0085\u001b[31m"), /##\[|[\u2028\u0085\u001b]/);
    assert.equal(summary(result).split("\n").length, 6);
    assert.match(summary(result), /x\\\|y/);
  },
};

for (const [name, check] of Object.entries(checks)) {
  reset();
  try { await check(); } catch (error) {
    console.error("FAIL " + name);
    throw error;
  }
}
console.log(`PASS module rules and collector (${Object.keys(checks).length} scenarios)`);
await import("./check-schedule.mjs");
