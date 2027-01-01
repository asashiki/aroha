// Builds the official catalogs and holds the rules every published module has to meet.
//   node Tools/build-catalog.mjs             write modules/catalog*.json
//   node Tools/build-catalog.mjs --check     fail when they are out of date
//   node Tools/build-catalog.mjs --module X  check one module folder before publishing it
//
// One bad entry makes Aroha 2.0.4–2.0.8 refuse the whole official file, so these rules must stay at least as strict
// as `CatalogFiles.valid` plus Swift's decoding. Never add a config type here: old clients cannot decode it.
import { execFile } from "node:child_process";
import { readFileSync, readdirSync, realpathSync, writeFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { Script } from "node:vm";
import assert from "node:assert/strict";

const root = new URL("../modules/", import.meta.url);
const platforms = ["macos", "ios", "android", "windows", "linux"];
const capabilities = ["settings", "fetch", "playback", "menu", "overlay.text", "tracks", "markers", "mpv", "video.filters", "pages", "service",
  "ai", "subtitles", "danmaku", "cache", "actions", "skins", "player.buttons", "home", "detail"];
// What a module may read, as the person installing it is told.
const accessLabels = { library: "能看到你在追的作品", history: "能看到你的观看记录" };
// Programs the app installs and runs, each for one official module.
const services = { "ani-rss": { module: "aroha.anirss", label: "下载番剧的程序" } };
// What a module may ask of the AI service in the settings. It costs the user money, so only official modules get it.
const aiUses = ["chat", "transcribe"];
const idPattern = /^[a-z][a-z0-9_-]*(\.[a-z0-9_-]+)+$/;
const versionPattern = /^\d{1,8}(\.\d{1,8}){0,3}$/;
const domainPattern = /^(?=.{1,253}(:|$))([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+([a-z]{2,63}|xn--[a-z0-9-]{0,58}[a-z0-9])(:[1-9]\d{0,4})?$/;
const homepagePattern = /^https:\/\/[A-Za-z0-9.-]+(:\d{1,5})?(\/([\w\-.~:/?@!$&'()*+,;=]|%[0-9A-Fa-f]{2})*)?(#([\w\-.~:/?@!$&'()*+,;=]|%[0-9A-Fa-f]{2})*)?$/;
// Control characters and invisible direction marks can make a name read as something else.
const hidden = /[\p{Cc}\u061c\u180e\u200b\u200e\u200f\u2028-\u202e\u2060-\u206f\ufeff]/u;
// How the apps list the official modules: the most useful first. One that is missing here comes last.
const order = ["aroha.translate", "aroha.anirss", "aroha.schedule", "aroha.speech", "aroha.ratings", "aroha.aniskip", "aroha.filters", "aroha.stats"];

export const maxScript = 1048576;
export const maxManifest = 16384;

const manifestKeys = ["id", "name", "summary", "symbol", "tint", "version", "apiVersion", "requires", "author", "kind",
  "enabledByDefault", "config", "category", "homepageURL", "hosts", "platforms", "minAppVersion", "access", "service", "ai"];
const fieldKeys = ["key", "title", "help", "type", "defaultValue", "options", "min", "max", "step"];

const isObject = value => typeof value === "object" && value !== null && !Array.isArray(value);
const pick = (value, keys) => Object.fromEntries(Object.entries(value).filter(([key]) => keys.includes(key)));

export function compareVersions(a, b) {
  const [x, y] = [a, b].map(version => version.split(".").map(Number));
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    const difference = (x[i] ?? 0) - (y[i] ?? 0);
    if (difference) return difference;
  }
  return 0;
}

function textError(value, name, max, { min = 1, lines = false } = {}) {
  if (typeof value !== "string") return `${name} 必须是文字`;
  // Swift refuses to decode a file with half a surrogate pair in it.
  if (!value.isWellFormed() || hidden.test(lines ? value.replaceAll("\n", "") : value)) return `${name} 含有不可见的控制字符`;
  if (value.trim().length < min) return `${name} 不能为空`;
  if ([...value].length > max) return `${name} 超过 ${max} 个字符`;
}

function hostError(host, config) {
  if (typeof host !== "string") return "hosts 的每一项都必须是文字";
  if (host.startsWith("config:")) {
    const field = config.find(field => isObject(field) && field.key === host.slice(7));
    if (field?.type !== "text") return `hosts 的 ${host} 要对应 config 里一个 type 为 text 的设置项`;
    if (field.defaultValue) return `设置项 ${field.key} 是用户自己填的地址，不能带 defaultValue`;
    return;
  }
  const port = Number(host.split(":")[1] ?? 443);
  if (!domainPattern.test(host) || port > 65535) {
    return `hosts 的 ${host} 不是可用的域名。只写小写域名，如 api.example.com，不带 https://、路径、通配符，也不能是 IP`;
  }
  if (/\.(localhost|local|internal|lan|home|arpa)(:|$)/.test(host)) return `hosts 的 ${host} 是内部域名。局域网地址请让用户在设置里填`;
}

function fieldErrors(field, index) {
  const name = `config 第 ${index + 1} 项`;
  if (!isObject(field)) return [`${name} 必须是对象`];
  const errors = [];
  if (typeof field.key !== "string" || !/^[a-zA-Z0-9_-]{1,80}$/.test(field.key) || field.key === "enabled") {
    errors.push(`${name} 的 key 只能用字母、数字、_ 和 -，且不能是 enabled`);
  }
  errors.push(textError(field.title, `${name} 的 title`, 100));
  if (field.help !== undefined) errors.push(textError(field.help, `${name} 的 help`, 1000, { min: 0, lines: true }));
  if (field.defaultValue !== undefined) {
    errors.push(textError(field.defaultValue, `${name} 的 defaultValue`, 1000, { min: 0, lines: true }));
  }
  for (const key of ["min", "max", "step"]) {
    if (field[key] !== undefined && !(Number.isFinite(field[key]) && Math.abs(field[key]) < 1e12)) errors.push(`${name} 的 ${key} 必须是数字`);
  }
  const options = field.options;
  if (options !== undefined && !(Array.isArray(options) && options.every(option => isObject(option) &&
      !textError(option.value, "", 100, { min: 0 }) && !textError(option.label, "", 100)))) {
    errors.push(`${name} 的 options 每一项都要有文字 value 和 label`);
  } else if (field.type === "choice") {
    // Swift compares strings by canonical equivalence.
    const values = new Set((options ?? []).map(option => option.value.normalize()));
    if (!values.size || options.length > 100 || values.size !== options.length) {
      errors.push(`${name} 需要 1 到 100 个 value 不重复的 options`);
    } else if (field.defaultValue !== undefined && !options.some(option => option.value === field.defaultValue)) {
      errors.push(`${name} 的 defaultValue 不在 options 里`);
    }
  }
  switch (field.type) {
  case "text": case "choice": break;
  case "secret":
    if (field.defaultValue) errors.push(`${name} 是密钥，不能带 defaultValue`);
    break;
  case "toggle":
    if (![undefined, "true", "false"].includes(field.defaultValue)) errors.push(`${name} 的 defaultValue 只能是 "true" 或 "false"`);
    break;
  case "number": case "slider":
    if (field.step !== undefined && !(field.step > 0)) errors.push(`${name} 的 step 必须大于 0`);
    if ((field.type === "slider" || (field.min !== undefined && field.max !== undefined)) && !((field.max ?? 1) > (field.min ?? 0))) {
      errors.push(`${name} 的 max 必须大于 min`);
    }
    // Compare the number, not the digits: 999999999999.99999 rounds up to 1e12, which the app refuses.
    if (field.defaultValue !== undefined && !(/^-?\d{1,12}(\.\d{1,12})?$/.test(field.defaultValue) && Math.abs(Number(field.defaultValue)) < 1e12)) {
      errors.push(`${name} 的 defaultValue 必须是写成文字的数字，如 "12"`);
    }
    break;
  default: errors.push(`${name} 的 type 只能是 toggle、text、secret、number、choice、slider`);
  }
  return errors;
}

/** Every reason a manifest cannot be published, in the author's language. Empty when it is fine. */
export function manifestErrors(m) {
  if (!isObject(m)) return ["manifest.json 必须是一个 JSON 对象"];
  const errors = [];
  const need = (ok, message) => { if (!ok) errors.push(message); };
  const matches = (value, pattern) => typeof value === "string" && pattern.test(value);
  const list = (value, max) => Array.isArray(value) && value.length <= max && new Set(value).size === value.length;

  need(matches(m.id, idPattern) && m.id.length <= 96, "id 要写成 mira.subs 这样：小写字母开头，至少两段，用点分开，最多 96 个字符");
  need(matches(m.version, versionPattern), "version 要写成 1.2.0 这样的点分数字");
  need(m.kind === "script", 'kind 必须是 "script"');
  need(m.apiVersion === 1, "apiVersion 必须是 1");
  need(typeof m.enabledByDefault === "boolean", "enabledByDefault 必须是 true 或 false");
  need(matches(m.symbol, /^[a-zA-Z0-9_.-]{1,100}$/), "symbol 要填 SF Symbols 图标名");
  need(matches(m.tint, /^#[a-fA-F0-9]{6}$/), "tint 要写成 #RRGGBB");
  errors.push(textError(m.name, "name", 80), textError(m.summary, "summary", 1000, { lines: true }), textError(m.category, "category", 32));
  if (m.author !== undefined) errors.push(textError(m.author, "author", 100));
  if (m.homepageURL !== undefined) {
    need(matches(m.homepageURL, homepagePattern) && m.homepageURL.length <= 300 && URL.canParse(m.homepageURL), "homepageURL 必须是不带账号密码的 https 网址");
  }
  if (m.requires !== undefined) {
    need(list(m.requires, 32) && m.requires.every(key => capabilities.includes(key)), "requires 只能从这些里选：" + capabilities.join("、"));
  }

  const config = Array.isArray(m.config) ? m.config : [];
  need(Array.isArray(m.config) && config.length <= 48, "config 必须是数组，最多 48 项。没有设置就写 []");
  errors.push(...config.slice(0, 48).flatMap(fieldErrors));
  need(new Set(config.map(field => field?.key)).size === config.length, "config 里有重复的 key");

  if (m.hosts !== undefined) {
    if (list(m.hosts, 16)) errors.push(...m.hosts.map(host => hostError(host, config)));
    else errors.push("hosts 必须是数组，最多 16 项，不能重复");
  }
  if (m.access !== undefined) {
    need(list(m.access, 2) && m.access.every(key => Object.hasOwn(accessLabels, key)),
      "access 只能从这些里选：" + Object.keys(accessLabels).join("、") + "，不能重复");
  }
  if (m.service !== undefined) {
    const service = typeof m.service === "string" && Object.hasOwn(services, m.service) && services[m.service];
    need(service, "service 只能从这些里选：" + Object.keys(services).join("、"));
    need(!service || m.id === service.module, `service 只给官方模块 ${service.module} 用`);
  }
  // Apps that don't know the field go by `requires`: without it there they would install the module and it could do nothing.
  need((m.service !== undefined) === (Array.isArray(m.requires) && m.requires.includes("service")), 'service 要和 requires 里的 "service" 一起写');
  if (m.ai !== undefined) {
    need(list(m.ai, aiUses.length) && m.ai.length && m.ai.every(key => aiUses.includes(key)), "ai 只能从这些里选：" + aiUses.join("、") + "，不能重复");
  }
  need((m.ai !== undefined) === (Array.isArray(m.requires) && m.requires.includes("ai")), 'ai 要和 requires 里的 "ai" 一起写');
  if (m.platforms !== undefined) {
    need(list(m.platforms, platforms.length) && m.platforms.length && m.platforms.every(key => platforms.includes(key)),
      "platforms 只能从这些里选：" + platforms.join("、") + "。不限平台就不写");
  }
  if (m.minAppVersion !== undefined) need(matches(m.minAppVersion, versionPattern), "minAppVersion 要写成 2.1.0 这样的点分数字");
  return errors.filter(Boolean);
}

/** Extra rules for modules that nobody reviews. */
export function communityErrors(manifest) {
  const errors = [];
  // `example.` belongs to the template, which would otherwise be published by whoever copies it first.
  if (/^(aroha|example)\./.test(manifest.id)) errors.push("id 不能用 aroha. 或 example. 开头，请换成自己的名字");
  if (manifest.service !== undefined || manifest.requires?.includes("service")) errors.push("service 只给官方模块用");
  if (manifest.ai !== undefined || manifest.requires?.includes("ai")) errors.push("ai 只给官方模块用");
  return errors;
}

/** Unknown keys stay out of the published files: a broken or deeply nested one makes apps refuse the whole list. */
export function cleanManifest(manifest) {
  return { ...pick(manifest, manifestKeys), config: manifest.config.map(field => ({
    ...pick(field, fieldKeys), ...(field.options && { options: field.options.map(option => pick(option, ["value", "label"])) }),
  })) };
}

export function parseJSON(data) {
  return JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(data));
}

/** Parses the script without running it. */
export function scriptErrors(data) {
  if (!data.length || data.length > maxScript) return ["main.js 不能为空，也不能超过 1 MiB"];
  let source;
  try { source = new TextDecoder("utf-8", { fatal: true }).decode(data); } catch { return ["main.js 不是 UTF-8 文本"]; }
  if (source.includes("\0") || !source.trim()) return ["main.js 没有内容或含有空字符"];
  try { new Script(source, { filename: "main.js" }); } catch (error) { return ["main.js 有语法错误：" + error.message.slice(0, 200)]; }
  return [];
}

/** `scriptErrors` with a time limit. A hostile file can hold V8's parser for minutes, and only a kill stops it. */
export function parseScript(data, timeout = 5000) {
  return new Promise(resolve => {
    const child = execFile(process.execPath, [fileURLToPath(import.meta.url), "--parse"], { env: {}, timeout, killSignal: "SIGKILL" },
      (error, output) => resolve(error ? [error.killed ? "main.js 太复杂，解析超时" : "main.js 无法解析"] : JSON.parse(output)));
    child.stdin.on("error", () => {}); // It was killed before it read everything.
    child.stdin.end(data);
  });
}

export function takedownErrors(list) {
  if (!isObject(list) || list.schema !== 1 || !Array.isArray(list.modules) || list.modules.length > 500) {
    return ["takedowns.json 要写成 { \"schema\": 1, \"modules\": [] }"];
  }
  const ids = new Set();
  return list.modules.flatMap((entry, index) => {
    const name = `takedowns.json 第 ${index + 1} 项`;
    if (!isObject(entry)) return [`${name} 必须是对象`];
    const errors = [textError(entry.reason, `${name} 的 reason`, 100)];
    if (typeof entry.id !== "string" || !idPattern.test(entry.id) || entry.id.length > 96) errors.push(`${name} 的 id 不正确`);
    else if (ids.has(entry.id)) errors.push(`${name} 的 id 重复`);
    ids.add(entry.id);
    if (entry.fixedIn !== undefined && !(typeof entry.fixedIn === "string" && versionPattern.test(entry.fixedIn))) errors.push(`${name} 的 fixedIn 要写成版本号`);
    if (entry.repo !== undefined && !(typeof entry.repo === "string" && /^[\w.-]+\/[\w.-]+$/.test(entry.repo))) errors.push(`${name} 的 repo 要写成 owner/name`);
    // `repo` bars the repository for good, `fixedIn` lets it back in.
    if (entry.repo !== undefined && entry.fixedIn !== undefined) errors.push(`${name} 的 repo 和 fixedIn 只能写一个`);
    const extra = Object.keys(entry).filter(key => !["id", "reason", "fixedIn", "repo"].includes(key));
    if (extra.length) errors.push(`${name} 有不认识的字段：${extra.join("、")}`);
    return errors.filter(Boolean);
  });
}

export function takedown(list, id, version) {
  return list.find(entry => entry.id === id && !(entry.fixedIn && compareVersions(version, entry.fixedIn) >= 0));
}

export function readTakedowns() {
  const data = readFileSync(new URL("takedowns.json", root));
  const list = parseJSON(data);
  assert.deepEqual(takedownErrors(list), []);
  assert(data.length <= 65536, "takedowns.json 超过 64 KiB");
  return list.modules;
}

/** Every module in modules/, taken down or not. */
export function readOfficial() {
  const ids = new Set();
  return readdirSync(root, { withFileTypes: true })
    .filter(f => f.isDirectory() && f.name.endsWith(".arohaplugin"))
    .map(f => f.name).sort().map(dir => {
      assert.match(dir, /^[a-z0-9][a-z0-9_-]{0,94}\.arohaplugin$/);
      const folder = new URL(dir + "/", root);
      const manifest = parseJSON(readFileSync(new URL("manifest.json", folder)));
      const data = readFileSync(new URL("main.js", folder));
      assert.deepEqual([...manifestErrors(manifest), ...scriptErrors(data)], [], dir);
      assert(!ids.has(manifest.id), "Duplicate plugin id: " + manifest.id);
      ids.add(manifest.id);
      return { manifest: cleanManifest(manifest), path: "modules/" + dir, sha256: createHash("sha256").update(data).digest("hex") };
    });
}

function publish(name, entries, check) {
  const json = JSON.stringify({ schema: 1, plugins: entries }, null, 2) + "\n";
  assert(entries.length <= 200 && Buffer.byteLength(json) <= 524288);
  const file = new URL(name, root);
  if (check) assert.equal(readFileSync(file, "utf8"), json, "Run node Tools/build-catalog.mjs");
  else writeFileSync(file, json);
}

function build(check) {
  const takedowns = readTakedowns();
  const official = readOfficial(), place = ({ manifest }) => order.indexOf(manifest.id) + 1 || order.length + 1;
  for (const id of order) assert(official.some(({ manifest }) => manifest.id === id), "No such module: " + id);
  const plugins = official.filter(({ manifest }) => !takedown(takedowns, manifest.id, manifest.version)).sort((a, b) => place(a) - place(b));
  publish("catalog-v2.json", plugins, check);
  // 2.0.4–2.0.5 already register AniSkip in the app and cannot install filter packs. A module with pages is listed for
  // them all the same: no release up to 2.0.8 knows "pages", so it is shown as incompatible and cannot be installed.
  const legacy = new Set(["settings", "fetch", "playback", "menu", "overlay.text", "tracks", "markers", "mpv"]);
  publish("catalog.json", plugins.filter(({ manifest }) => manifest.id !== "aroha.aniskip" &&
    (manifest.requires?.includes("pages") || (manifest.requires ?? []).every(key => legacy.has(key)))), check);
  console.log(plugins.length + " modules");
}

async function checkModule(path) {
  const folder = resolve(path);
  const official = folder.startsWith(fileURLToPath(root));
  const read = name => { try { return readFileSync(resolve(folder, name)); } catch { return null; } };
  const [json, script] = [read("manifest.json"), read("main.js")];
  const errors = [];
  let manifest;
  if (!json) errors.push("没有 manifest.json");
  else if (json.length > maxManifest) errors.push("manifest.json 超过 16 KiB");
  else try { manifest = parseJSON(json); } catch (error) { errors.push("manifest.json 不是合法的 JSON：" + error.message); }
  if (manifest !== undefined) {
    errors.push(...manifestErrors(manifest));
    if (!errors.length && !official) errors.push(...communityErrors(manifest));
  }
  errors.push(...(script ? await parseScript(script) : ["没有 main.js"]));
  if (errors.length) {
    console.error(errors.map(error => "✗ " + error).join("\n"));
    process.exitCode = 1;
    return;
  }
  const unknown = Object.keys(manifest).filter(key => !manifestKeys.includes(key));
  if (unknown.length) console.log("提醒：不认识的字段不会发布：" + unknown.join("、"));
  if (!official && !readdirSync(folder).some(name => /^(un)?licen[cs]e|^copying/i.test(name))) {
    console.log("提醒：没有许可证文件。GitHub 识别不到许可证就不会收录");
  }
  console.log(`通过：${manifest.name} ${manifest.id} v${manifest.version}`);
  console.log("可访问：" + (manifest.hosts?.length ? manifest.hosts.join("、") : "不联网"));
  console.log("可读取：" + (manifest.access?.length ? manifest.access.map(key => accessLabels[key]).join("、") : "不读取"));
  if (manifest.service) console.log("会运行：" + services[manifest.service].label);
  if (manifest.ai) console.log("会使用：用户在设置里填的 AI 服务，可能产生费用");
}

if (process.argv[1] && import.meta.url === pathToFileURL(realpathSync(process.argv[1])).href) {
  const [mode, path] = process.argv.slice(2);
  if (mode === "--module" && path) await checkModule(path);
  else if (mode === "--parse") process.stdout.write(JSON.stringify(scriptErrors(readFileSync(0))));
  else if (mode === undefined || mode === "--check") build(mode === "--check");
  else {
    console.error("用法：node Tools/build-catalog.mjs [--check | --module <文件夹>]");
    process.exitCode = 2;
  }
}
