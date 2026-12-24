// Collects unofficial modules from GitHub repositories tagged `aroha-module` into the Pages site directory:
//   GITHUB_TOKEN=… node Tools/collect-modules.mjs --out _site [--first-run]
//
// Everything a repository supplies is untrusted. Scripts are parsed and never run, names are matched before they become
// paths, and the token only goes to api.github.com. The published site is also the memory between runs: who owns an id,
// what was published under which version, and the last good copy of a module whose repository is broken right now.
import { appendFileSync, mkdirSync, realpathSync, writeFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { dirname, join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { pathToFileURL } from "node:url";
import { parseArgs } from "node:util";
import {
  cleanManifest, communityErrors, compareVersions, manifestErrors, maxManifest, maxScript, parseJSON, parseScript,
  readOfficial, readTakedowns, takedown,
} from "./build-catalog.mjs";

const api = "https://api.github.com";
const site = "https://aroha.win";
const KiB = 1024;
const MiB = 1024 * KiB;
// Apps read 1 MiB of list. The rest is for listed repositories that get a longer name later.
const defaults = { repos: 300, perOwner: 10, idsPerRepo: 5, modules: 300, feed: 928 * KiB, total: 64 * MiB, license: 128 * KiB, parse: 5000,
  register: 12 * MiB };

const sha256 = data => createHash("sha256").update(data).digest("hex");
const folderOf = (id, commit) => `modules/community/${id}/${commit}`;
const recognized = license => license?.spdx_id && license.spdx_id !== "NOASSERTION";
/** An error after which the previous version goes too. */
const gone = message => Object.assign(new Error(message), { gone: true });

const sorted = value => Array.isArray(value) ? value.map(sorted) : value && typeof value === "object"
  ? Object.fromEntries(Object.keys(value).sort().map(key => [key, sorted(value[key])])) : value;
/** Identifies what a version contains: the script and everything the manifest says, whatever the key order. */
const fingerprint = ({ manifest: { homepageURL, ...manifest }, sha256: script }) => sha256(JSON.stringify([sorted(manifest), script]));

/** Text from a repository must not start a workflow command (`::name::`, `##[name]`) or break the summary table. */
export function quote(text) {
  const line = String(text).replace(/[\p{C}\p{Zl}\p{Zp}]/gu, "?").replace(/:(?=:)/g, ": ").replace(/#(?=#?\[)/g, "# ");
  return line.length > 200 ? line.slice(0, 200) + "…" : line;
}

async function each(items, width, work) {
  const queue = [...items];
  await Promise.all(Array.from({ length: width }, async () => {
    while (queue.length) await work(queue.shift());
  }));
}

export async function collect({
  topic = "aroha-module", token, fetch = globalThis.fetch, firstRun = false, retryDelay = 5000, limits: custom,
  official = new Set(readOfficial().map(({ manifest }) => manifest.id)), takedowns = readTakedowns(),
} = {}) {
  const limits = { ...defaults, ...custom };
  // Whatever GitHub has not answered by then counts as failed, so its previous version stays.
  const deadline = AbortSignal.timeout(10 * 60_000);

  /** The body, or null when it is longer than `limit`. */
  async function read(response, limit) {
    const chunks = [];
    let size = 0;
    for await (const chunk of response.body ?? []) {
      size += chunk.length;
      if (size > limit) return null;
      chunks.push(chunk);
    }
    return Buffer.concat(chunks);
  }

  async function get(url, name, limit, accept = "application/vnd.github+json") {
    const github = url.startsWith(api + "/");
    const headers = { "User-Agent": "aroha-module-collector" };
    if (github) Object.assign(headers, { Accept: accept, "X-GitHub-Api-Version": "2022-11-28" });
    if (github && token) headers.Authorization = "Bearer " + token;
    const timeout = AbortSignal.timeout(20_000);
    const signal = url.startsWith(site + "/") ? timeout : AbortSignal.any([timeout, deadline]);
    let response, body;
    try {
      response = await fetch(url, { headers, redirect: "error", signal });
      body = await read(response, response.status === 200 ? limit : 64 * KiB);
    } catch (error) {
      throw new Error(`取 ${name} 失败：${error.cause?.code ?? error.name}`);
    }
    const { status } = response;
    if (status === 200 && body) return body;
    if (status === 200) throw Object.assign(new Error(`${name} 超过 ${Math.round(limit / KiB)} KiB`), { status });
    let blocked = status === 451;
    // Rate limits are 403 as well. Only a repository GitHub took down has `block`.
    if (status === 403) try { blocked = Boolean(parseJSON(body).block); } catch { /* Not GitHub's own answer. */ }
    throw Object.assign(blocked ? gone("GitHub 屏蔽了这个仓库") : new Error(`取 ${name} 失败：HTTP ${status}`), { status });
  }

  /** From aroha.win. Publishing without what it holds would lose it for good, so trouble there ends the run. */
  async function online(path, name, limit) {
    for (let attempt = 1; ; attempt++) {
      try {
        return await get(`${site}/${path}`, name, limit);
      } catch (error) {
        if (error.status === 200 || error.status === 404) throw error;
        if (attempt === 3) throw Object.assign(new Error(`官网暂时读不到，没有发布。${error.message}`), { stop: true });
        await sleep(retryDelay * attempt);
      }
    }
  }

  // MARK: Previous run

  async function published(name, limit) {
    let data;
    try {
      data = await online("modules/" + name, name, limit);
    } catch (error) {
      if (error.status === 404) return;
      throw error;
    }
    const value = parseJSON(data);
    if (value.schema !== 1) throw new Error(`线上的 ${name} 格式不对`);
    return value;
  }

  const [feed, ids] = await Promise.all([published("community.json", MiB), published("community-ids.json", 16 * MiB)]);
  if (!feed !== !ids) throw new Error("线上的 community.json 和 community-ids.json 只剩一个，没有发布。请重新部署上一次成功的运行");
  if (!feed && !firstRun) {
    throw new Error("线上没有 ID 登记表，没有发布。从未发布过：手动运行 Modules 并勾选「首次运行」。" +
      "发布过：确认 Settings → Pages 的 Source 是 GitHub Actions，再重新部署上一次成功的运行，不要勾选「首次运行」");
  }
  // id → { repoId, version, sha256, license, bytes }: its owner forever, and the highest version ever published.
  const registry = new Map(Object.entries(ids?.ids ?? {}));
  const previous = new Map((feed?.plugins ?? []).filter(({ manifest, path, source }) =>
    !manifestErrors(manifest).length && path === folderOf(manifest.id, source.commit)).map(entry => [entry.source.repoId, entry]));

  // MARK: Rules

  // A renamed repository keeps its number, so the number behind the taken-down id counts too.
  const banned = new Set(takedowns.filter(entry => entry.repo).map(entry => registry.get(entry.id)?.repoId));
  const bannedNames = new Set(takedowns.filter(entry => entry.repo).map(entry => entry.repo.toLowerCase()));

  const isBanned = repo => banned.has(repo.id) || bannedNames.has(repo.full_name.toLowerCase());

  /** Why this repository is not listed at all, whatever is in it. */
  function repoError(repo) {
    if (!/^[\w.-]+\/[\w.-]+$/.test(repo.full_name)) return "仓库名无法识别";
    if (isBanned(repo)) return "仓库已下架";
    if (repo.private || repo.disabled) return "仓库不可用";
    if (repo.fork) return "是 fork";
    if (repo.archived) return "已归档";
    if (!repo.topics?.includes(topic)) return "没有标签 " + topic;
    if (!recognized(repo.license)) return "GitHub 识别不到许可证";
  }

  function moduleError(manifest, repoId) {
    const { id, version } = manifest;
    const removed = takedown(takedowns, id, version);
    if (removed) return "已下架：" + removed.reason;
    if (official.has(id)) return `ID ${id} 属于官方模块`;
    if (registry.has(id)) return registry.get(id).repoId === repoId ? undefined : `ID ${id} 已登记给另一个仓库`;
    if ([...registry.values()].filter(record => record.repoId === repoId).length >= limits.idsPerRepo) return "这个仓库换过太多次 ID";
  }

  // MARK: One repository

  const describe = (entry, repo) => ({
    ...entry,
    manifest: { ...entry.manifest, homepageURL: "https://github.com/" + repo.full_name },
    source: { ...entry.source, repo: repo.full_name, stars: repo.stargazers_count },
  });

  /** Commit, licence and current name, all by number: after a rename the old name can belong to someone else. */
  async function identify(repo) {
    const ask = (path, name, limit, missing, accept) => get(`${api}/repositories/${repo.id}${path}`, name, limit, accept)
      .catch(error => { throw error.status === 404 ? gone(missing) : error; });
    const commit = String(await ask("/commits/HEAD", "最新提交", 100, "仓库不存在了", "application/vnd.github.sha")).trim();
    if (!/^[a-f0-9]{40}$/.test(commit)) throw new Error("最新提交无法识别");
    const { license, content, html_url } = parseJSON(await ask("/license?ref=" + commit, "许可证", 2 * limits.license, "GitHub 识别不到许可证"));
    if (!recognized(license)) throw gone("GitHub 识别不到许可证");
    const full_name = /^https:\/\/github\.com\/([\w.-]+\/[\w.-]+)\/blob\//.exec(html_url)?.[1];
    if (!full_name) throw new Error("仓库名无法识别");
    return { repo: { ...repo, full_name }, commit, license: license.spdx_id, text: Buffer.from(content ?? "", "base64") };
  }

  async function download({ repo, commit, license, text }) {
    if (!text.length || text.length > limits.license) throw new Error("许可证文件是空的或过大");
    const raw = (name, limit) => get(`https://raw.githubusercontent.com/${repo.full_name}/${commit}/${name}`, name, limit)
      .catch(error => { throw error.status === 404 ? new Error("仓库根目录没有 " + name) : error; });
    const [json, script] = await Promise.all([raw("manifest.json", maxManifest), raw("main.js", maxScript)]);
    let manifest;
    try { manifest = parseJSON(json); } catch { throw new Error("manifest.json 不是合法的 JSON"); }
    const errors = manifestErrors(manifest);
    if (!errors.length) errors.push(...communityErrors(manifest));
    errors.push(...await parseScript(script, limits.parse));
    if (errors.length) throw new Error(errors.slice(0, 3).join("；"));
    const refused = moduleError(manifest, repo.id);
    if (refused) throw new Error(refused);
    const entry = {
      manifest: cleanManifest(manifest), path: folderOf(manifest.id, commit), sha256: sha256(script),
      source: { repo: repo.full_name, repoId: repo.id, commit, stars: repo.stargazers_count, license },
    };
    return { repo, entry: describe(entry, repo), script, text };
  }

  /** Publishes the version that is online now once more. */
  async function keep(repo, note) {
    const old = previous.get(repo.id);
    // The repository itself may be out of reach, so this is the only check it gets.
    const refused = isBanned(repo) ? "仓库已下架" : moduleError(old.manifest, repo.id);
    if (refused) throw new Error(refused);
    const [script, text] = await Promise.all([
      online(old.path + "/main.js", "上一版 main.js", maxScript), online(old.path + "/LICENSE", "上一版许可证", limits.license),
    ]);
    if (sha256(script) !== old.sha256) throw new Error("上一版 main.js 校验不符");
    return { repo, entry: describe(old, repo), script, text, note };
  }

  const rows = [];
  const skip = (repo, reason) => { rows.push({ repo: repo.full_name, result: "跳过", reason }); };
  const candidates = [];

  /** The listed version, or undefined after noting why there is none. */
  async function fallback(repo, reason) {
    if (!previous.has(repo.id)) return skip(repo, reason);
    try { return await keep(repo, reason); } catch (error) {
      if (error.stop) throw error;
      skip(repo, error.message === reason ? reason : `${reason}；上一版也不能用：${error.message}`);
    }
  }

  async function visit(listing) {
    const old = previous.get(listing.id);
    // Until GitHub confirms the name behind the number, the published one is the safer guess.
    let repo = old ? { ...listing, full_name: old.source.repo } : listing;
    let fresh;
    try {
      const head = await identify(listing);
      repo = head.repo;
      if (isBanned(repo)) throw gone("仓库已下架");
      fresh = await download(head);
    } catch (error) {
      return error.gone ? skip(repo, error.message) : fallback(repo, error.message);
    }
    const { id, version } = fresh.entry.manifest;
    const record = registry.get(id);
    if (!record) return fresh;
    // Apps offer an update by version, so one number must never stand for two contents, not even after a break.
    const change = compareVersions(version, record.version);
    if (change < 0) return fallback(repo, `版本号比发布过的 v${record.version} 小`);
    if (change === 0 && fingerprint(fresh.entry) !== record.sha256) return fallback(repo, "内容变了，但版本号没有变大");
    // A commit that changed nothing here keeps the address people may be downloading from. The licence shown, its file
    // and the commit belong together, so a new licence text moves all three.
    if (change === 0 && old?.manifest.id === id && sha256(fresh.text) === record.license) fresh.entry = describe(old, repo);
    return fresh;
  }

  const settle = async (repo, result) => {
    const candidate = await result;
    if (candidate) candidates.push(candidate);
  };

  // MARK: Find repositories

  const found = new Map();
  try {
    for (let page = 1; page <= 10; page++) {
      const { items } = parseJSON(await get(`${api}/search/repositories?q=topic:${topic}+archived:false` +
        `&sort=stars&order=desc&per_page=100&page=${page}`, "搜索结果", 16 * MiB));
      for (const repo of items) found.set(repo.id, repo);
      if (items.length < 100) break;
    }
  } catch (error) {
    rows.push({ repo: "GitHub 搜索", result: "失败", reason: error.message });
  }
  // The search index can be late, incomplete or down. Ask about each listed repository before dropping it.
  await each([...previous.values()].filter(({ source }) => !found.has(source.repoId)), 6, async ({ source }) => {
    try {
      found.set(source.repoId, parseJSON(await get(`${api}/repositories/${source.repoId}`, "仓库信息", MiB)));
    } catch (error) {
      const repo = { id: source.repoId, full_name: source.repo, stargazers_count: source.stars, created_at: "" };
      if (error.gone || error.status === 404) skip(repo, error.gone ? error.message : "仓库不存在了");
      else await settle(repo, fallback(repo, error.message));
    }
  });

  // Listed modules go first: a flood of new repositories must not push them out.
  const byAge = (a, b) => (a.created_at < b.created_at ? -1 : a.created_at > b.created_at ? 1 : a.id - b.id);
  const byRank = (a, b) => previous.has(b.id) - previous.has(a.id) || b.stargazers_count - a.stargazers_count || byAge(a, b);
  const perOwner = new Map();
  const queue = [];
  for (const repo of [...found.values()].sort(byRank)) {
    const reason = repoError(repo);
    const owner = repo.full_name.split("/")[0].toLowerCase();
    const count = perOwner.get(owner) ?? 0;
    if (reason) skip(repo, reason);
    else if (count >= limits.perOwner) skip(repo, `同一账号最多 ${limits.perOwner} 个模块`);
    else if (queue.length >= limits.repos) skip(repo, "候选仓库已满");
    else {
      perOwner.set(owner, count + 1);
      queue.push(repo);
    }
  }
  await each(queue, 6, repo => settle(repo, visit(repo)));

  // MARK: Settle new ids

  const claims = new Set();
  for (const candidate of [...candidates].sort((a, b) => byAge(a.repo, b.repo))) {
    const { id } = candidate.entry.manifest;
    if (registry.has(id)) continue;
    if (!claims.has(id)) { claims.add(id); continue; }
    candidates.splice(candidates.indexOf(candidate), 1);
    await settle(candidate.repo, fallback(candidate.repo, `ID ${id} 由更早创建的仓库使用`));
  }

  // MARK: Fill the list

  const lineSize = entry => Buffer.byteLength(JSON.stringify(entry)) + 1;
  // Every listed module first gets the room it has now. Bigger updates and new modules share what is left.
  const used = { count: 0, feed: 100, bytes: 0 };
  const occupy = (size, sign) => { for (const key in used) used[key] += sign * size[key]; };
  const nothing = { count: 0, feed: 0, bytes: 0 };
  const rooms = new Map();
  for (const { repo } of candidates) {
    const old = previous.get(repo.id);
    if (!old) continue;
    const room = { count: 1, feed: lineSize(describe(old, repo)), bytes: registry.get(old.manifest.id).bytes };
    rooms.set(repo.id, room);
    occupy(room, 1);
  }

  // Ids are never given back, and the next run has to be able to read the register.
  let registerSize = Buffer.byteLength(JSON.stringify(Object.fromEntries(registry)));
  const chosen = [];
  for (let candidate of candidates.sort((a, b) => byRank(a.repo, b.repo))) {
    const { repo } = candidate;
    const room = rooms.get(repo.id) ?? nothing;
    const weigh = ({ entry, script, text }) => ({ count: 1, feed: lineSize(entry), bytes: script.length + text.length });
    let size = weigh(candidate);
    occupy(room, -1);
    const fits = [["count", limits.modules], ["feed", limits.feed], ["bytes", limits.total]]
      .every(([key, limit]) => size[key] <= room[key] || used[key] + size[key] <= limit);
    const registerFull = registerSize >= limits.register && !registry.has(candidate.entry.manifest.id);
    if (registerFull || !fits) {
      candidate = await fallback(repo, registerFull ? "ID 登记表已满，不再登记新的 ID" : "目录已满");
      if (!candidate) continue;
      size = weigh(candidate);
    }
    occupy(size, 1);
    const { entry, text, note } = candidate;
    const { id, version } = entry.manifest;
    const record = { repoId: repo.id, version, sha256: fingerprint(entry), license: sha256(text), bytes: size.bytes };
    if (!registry.has(id)) registerSize += Buffer.byteLength(JSON.stringify({ [id]: record }));
    registry.set(id, record);
    chosen.push(candidate);
    rows.push({ repo: repo.full_name, result: `${id} v${version}`, reason: note ?? "" });
  }

  const files = new Map(chosen.flatMap(({ entry, script, text }) =>
    [[entry.path + "/main.js", script], [entry.path + "/LICENSE", text]]));
  const plugins = chosen.map(({ entry }) => entry).sort((a, b) =>
    b.source.stars - a.source.stars || (a.manifest.id < b.manifest.id ? -1 : 1));
  const list = JSON.stringify({ schema: 1, plugins }) + "\n";
  if (Buffer.byteLength(list) > MiB) throw new Error("community.json 超过 1 MiB，应用会拒绝读取");
  files.set("modules/community.json", list);
  files.set("modules/community-ids.json", JSON.stringify({ schema: 1, ids: Object.fromEntries([...registry].sort()) }) + "\n");
  return { files, plugins, rows };
}

export function save(out, files) {
  for (const [path, data] of files) {
    const file = join(out, path);
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, data);
  }
}

export function summary({ plugins, rows }) {
  const cell = text => quote(text).replace(/[\\`*_[\]<>|]/g, "\\$&");
  return [`### 非官方模块：${plugins.length} 个`, "", "| 仓库 | 结果 | 说明 |", "|---|---|---|",
    ...rows.map(row => `| ${cell(row.repo)} | ${cell(row.result)} | ${cell(row.reason)} |`), ""].join("\n");
}

if (process.argv[1] && import.meta.url === pathToFileURL(realpathSync(process.argv[1])).href) {
  const { values } = parseArgs({ options: { out: { type: "string" }, "first-run": { type: "boolean" } } });
  if (!values.out) {
    console.error("用法：node Tools/collect-modules.mjs --out <网站目录> [--first-run]");
    process.exit(2);
  }
  let result;
  try {
    result = await collect({ token: process.env.GITHUB_TOKEN, firstRun: values["first-run"] });
  } catch (error) {
    console.error(quote(error.message));
    process.exit(1);
  }
  save(values.out, result.files);
  for (const { repo, result: outcome, reason } of result.rows) console.log("- " + [repo, outcome, reason].filter(Boolean).map(quote).join("  "));
  console.log(result.plugins.length + " community modules");
  if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, summary(result));
}
