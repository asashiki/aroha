// Runs modules/anirss.arohaplugin/main.js against a stand-in for ani-rss: how it picks a group, numbers episodes and
// keeps shows apart, and every state of its page. Offline; the answers in anirss-samples/ are real ones, shortened.
//
//   node Examples/check-anirss.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createContext, Script } from "node:vm";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const main = new Script(read("../modules/anirss.arohaplugin/main.js"), { filename: "main.js" });
const sample = (id) => JSON.parse(read(`anirss-samples/${id}.json`));
const [box, herb, ranma, pack, gaps] = [548156, 568244, 637802, 661692, 701779].map(sample);
const NOW = Date.parse("2026-12-24T12:00:00Z"), MINUTE = 60000, DAY = 1440 * MINUTE;
const copy = (value) => structuredClone(value);

const cover = (id) => `https://lain.bgm.tv/r/400/pic/cover/l/00/00/${id}.jpg`;
const airing = (id, title, more) => ({ id, title, image: cover(id), region: "ja", watchers: 100, eps: 12, airings: [{ at: "2026-12-26T09:00Z", episode: 12 }], ...more });
const shows = [box.show, airing(568244, "药屋少女的呢喃 第三季"), airing(637802, "乱马1/2 第三季"), airing(661692, "愚者之夜"), gaps.show];

/** What Transmission reports for one task. */
const task = (folder, name, progress, more) => ({ hash: name, name, progress, completed: progress, size: 471 << 20, savePath: `/Movies/${folder}`, ...more });
const file = (path, days = 1) => ({ path, size: 1, date: NOW - days * 1440 * MINUTE });

// ---- ani-rss 4.1.3, as far as the module can tell

/** The episode number that ani-rss reads from a title. */
function numberIn(title, ani = box.draft) {
  const found = new RegExp(ani.customEpisodeStr).exec(title.trim().replace(/\[[A-Z\d]{8}]$/, "").trim())?.[ani.customEpisodeGroupIndex];
  const number = /\d+(\.5)?/.exec(found ?? "")?.[0];
  return number && !number.includes(".") ? Number(number) : null;
}

function aniRss(world) {
  const { list } = world;
  const out = (items) => items.filter((item) => Date.parse(item.publishedAt.replace(" ", "T")) <= world.now);
  const groups = (found) => copy(found ?? []).map((group) => ({ ...group, items: out(group.items) })).filter((group) => group.items.length);
  const items = (ani) => {
    const group = Object.values(world.data).flatMap((d) => Object.values(d.groups).flat()).find((g) => g.rss === ani.url);
    if (!group || ani.url.startsWith(world.deadFeed)) throw new Error("RSS 打不开");
    const kept = new Map();
    for (const { title, publishedAt } of out(group.items).sort((a, b) => a.publishedAt < b.publishedAt ? -1 : 1)) {
      if (ani.exclude.some((rule) => new RegExp(rule).test(title)) || ani.match.some((rule) => !new RegExp(rule).test(title))) continue;
      const number = numberIn(title, ani);
      if (number !== null) kept.set(number + ani.offset, { title, episode: number + ani.offset, pubDate: publishedAt });
    }
    return [...kept.values()].sort((a, b) => a.episode - b.episode);
  };
  /** One round of DownloadService.downloadAni. All that it reads is counted, also what `notDownload` refuses. */
  world.round = () => {
    for (const ani of list.filter((one) => one.enable)) {
      const all = items(ani), fresh = all.map((item) => item.episode).filter((n) => !world.got.includes(n) && !ani.notDownload.includes(n));
      world.got.push(...fresh);
      if (fresh.length) ani.currentEpisodeNumber = all.length;
      if (ani.totalEpisodeNumber > 0 && all.length >= ani.totalEpisodeNumber) ani.enable = false;
    }
  };
  const same = (a, b) => a.title === b.title && a.season === b.season;
  return {
    listAni() {
      if (list.some((ani) => !ani.id)) throw new Error("NullPointerException");
      return { total: list.length, weekList: [{ weekLabel: "星期日", items: copy(list) }, { weekLabel: "星期一", items: [] }] };
    },
    "rssSource/groups"({ source, id }) {
      if (world.down.has(source)) throw new Error(world.down.get(source));
      if (source !== "mikan") return groups(world.data[id]?.groups[source]);
      return groups(Object.values(world.data).map((d) => d.groups.mikan).find((g, i) => id.endsWith("/" + Object.keys(world.data)[i])));
    },
    "rssSource/list"({ source, text }) {
      if (world.down.has(source)) throw new Error(world.down.get(source));
      const found = shows.filter((s) => s.title.startsWith(text) && world.data[s.id]);
      return { weeks: [{ items: found.map((s) => ({ id: `https://mikanani.me/Home/Bangumi/${s.id}`, title: s.title })) }] };
    },
    rssToAni({ url, type, bgmUrl, subgroup, enable }) {
      return { ...copy(world.data[bgmUrl.split("/").at(-1)].draft), url, type, bgmUrl, subgroup, enable };
    },
    previewAni: (ani) => ({ downloadPath: "", items: items(ani), omitList: [] }),
    addAni(ani) {
      if (world.refuses) { list.push({}); throw new Error("NullPointerException"); }
      if (list.some((other) => same(other, ani))) throw new Error("订阅标题重复");
      list.push(copy(ani));
    },
    setAni({ currentEpisodeNumber, ...ani }) { Object.assign(list.find((other) => other.id === ani.id), copy(ani)); },
    deleteAni(ids) { list.splice(0, list.length, ...list.filter((ani) => !ids.includes(ani.id ?? null))); },
    batchEnable(ids, { value }) {
      if (world.down.has("batchEnable")) throw new Error(world.down.get("batchEnable"));
      for (const ani of list) if (ids.includes(ani.id)) ani.enable = value;
    },
    refreshAni() { throw new Error("存在未完成任务，请等待..."); },
    refreshAll() { if (world.busy) throw new Error("存在未完成任务，请等待..."); },
    rssStatus: () => ({ running: world.busy-- > 0 }),
    torrentsInfos: () => copy(world.tasks),
  };
}

// ---- Aroha

const TYPES = ["column", "row", "spacer", "divider", "text", "duration", "poster", "button", "picker", "week", "bars", "clock", "progress", "empty"];
const clean = (parts) => [parts].flat(Infinity).filter(Boolean);

/** The limits of docs/SCRIPT_API.md. One mistake and the app refuses the whole page. */
function validate(parts, depth = 1) {
  let count = 0;
  for (const part of clean(parts)) {
    assert(TYPES.includes(part.type) && depth <= 20, part.type);
    for (const key of ["text", "title", "label", "badge", "symbol", "id"]) assert(part[key] == null || (typeof part[key] === "string" && part[key].length <= 500), `${part.type}.${key}`);
    for (const key of ["gap", "width", "value"]) assert(part[key] === undefined || Number.isFinite(part[key]), `${part.type}.${key}`);
    for (const key of ["bold", "grow", "dim", "busy", "track"]) assert(part[key] === undefined || typeof part[key] === "boolean", `${part.type}.${key}`);
    if (part.type === "text") assert.equal(typeof part.text, "string");
    if (part.type === "progress") assert(part.value >= 0 && part.value <= 1);
    if (part.type === "button" && !part.title) assert(part.label, "a button without words needs a label");
    assert(part.image == null || part.image.startsWith("https://lain.bgm.tv/"), part.image);
    count += 1 + validate(part.children ?? [], depth + 1);
  }
  return count;
}

const JARGON = /RSS|种子|端口|密钥|Java|存在未完成任务|订阅标题重复|Exception/;

async function start({ data = {}, list = [], files = [], tasks = [], following = [], watched = {}, status, settings = {}, schedule = shows, width = 1100, open = true, now = NOW } = {}) {
  const world = {
    data, list: copy(list), files, tasks, following, watched, settings, schedule, down: new Map(), deadFeed: null, chapters: true, refuses: false, busy: 0,
    status: { state: "running", own: true, done: 0, total: 0, message: null, notice: null, ...status },
    now, got: [], calls: [], acts: [], toasts: [], parts: [], problem: null, timers: [], isOpen: false, width,
  };
  const server = aniRss(world);
  let openPage, draw, clicked = -Infinity, nextTimer = 1;

  const render = (f) => {
    const parts = f();
    assert(validate(parts) <= 3000);
    world.parts = clean(parts);
    assert.doesNotMatch(world.words().replaceAll("ani-rss", ""), JARGON);
  };
  const act = (name) => (value) => {
    assert(world.now - clicked <= 1000, `${name} only right after a click`);
    clicked = -Infinity;
    world.acts.push([name, copy(value)]);
  };
  const page = {
    get width() { return world.width; },
    get isOpen() { return world.isOpen; },
    show(f) { render(f); draw = f; },
    redraw() { if (draw) render(draw); },
    scrollTo() {},
  };
  const settle = async () => { for (let i = 0; i < 60; i++) await new Promise(setImmediate); };
  const run = async (work) => { try { await work(); } catch (e) { world.problem = e.message; } };

  Object.assign(world, {
    all: (test, parts = world.parts) => clean(parts).flatMap((part) => [...(test(part) ? [part] : []), ...world.all(test, part.children ?? [])]),
    words: () => world.all((p) => p.text || p.title || p.badge).flatMap((p) => [p.title, p.text, p.badge]).filter(Boolean).join("\n"),
    has: (text) => world.words().includes(text),
    find: (name) => world.all((p) => p.onTap && [p.title, p.text, p.label].includes(name))[0],
    section: (title) => world.parts.find((p) => p.children?.[0]?.text === title),
    async tap(name) {
      const part = world.find(name);
      assert(part && !part.busy, `nothing to click: ${name}`);
      clicked = world.now;
      world.problem = null;
      run(part.onTap);
      await settle();
    },
    async open() { world.isOpen = true; world.problem = null; run(() => openPage(page)); await settle(); },
    leave() { world.isOpen = false; },
    async pass(ms) {
      for (const end = world.now + ms; ;) {
        const [next] = world.timers.filter((t) => t.at <= end).sort((a, b) => a.at - b.at);
        world.now = next?.at ?? end;
        if (!next) return;
        world.timers.splice(world.timers.indexOf(next), 1);
        next.f();
        await settle();
      }
    },
    sent: (name) => world.calls.filter((call) => call.name === name),
  });

  const context = createContext({
    Date: class extends Date {
      constructor(...given) { super(...(given.length ? given : [world.now])); }
      static now() { return world.now; }
    },
    setTimeout: (f, ms) => { world.timers.push({ id: nextTimer, at: world.now + ms, f }); return nextTimer++; },
    clearTimeout: (id) => { world.timers = world.timers.filter((t) => t.id !== id); },
    aroha: {
      log() {}, toast: (text) => { assert.doesNotMatch(text, JARGON); world.toasts.push(text); },
      settings: { get: (key) => copy(world.settings[key]), set: (key, value) => { world.settings[key] = copy(value); } },
      async fetch(url) {
        const { hostname, pathname, searchParams: q } = new URL(url);
        if (hostname === "aroha.win" && world.schedule) return { status: 200, text: JSON.stringify({ shows: world.schedule }) };
        if (hostname !== "api.bgm.tv" || !world.chapters) return { status: 502, text: "" };
        assert.equal(pathname, "/v0/episodes");
        const { data, total } = world.data[q.get("subject_id")].chapters, from = Number(q.get("offset"));
        // People comment on an episode once they can see it somewhere: `out`, or else the evening it is on air. Before that there is only `chatter`.
        const listed = data.slice(from, from + Number(q.get("limit"))).map(({ out, talk = 20, chatter = 0, ...chapter }) =>
          ({ comment: world.now > (out ?? Date.parse(chapter.airdate) + DAY / 2) ? talk : chatter, ...chapter }));
        return { status: 200, text: JSON.stringify({ total, data: listed }) };
      },
      library: {
        following: async () => copy(world.following),
        async watched(ids) { assert(ids.length <= 200); return Object.fromEntries(ids.map((id) => [id, world.watched[id] ?? []])); },
      },
      service: {
        status: () => copy(world.status), files: async () => world.status.own ? copy(world.files) : [],
        async call(name, { query, body: given, timeout = 30 } = {}) {
          const body = given && JSON.parse(JSON.stringify(given)); // what is undefined doesn't travel
          world.calls.push({ name, query, body: copy(body), timeout });
          assert(world.status.state === "running" && server[name], name);
          return JSON.parse(JSON.stringify(server[name](copy(body), query) ?? null));
        },
        ...Object.fromEntries(["install", "connect", "restart", "openFolder", "play"].map((name) => [name, act(name)])),
      },
      pages: { add: (info, f) => { assert.equal(info.id, "auto"); openPage = f; } },
    },
  });
  main.runInContext(context);
  if (open) await world.open();
  return world;
}

/** Presses 订阅 in a world that knows only this show. */
async function subscribe(id, data, options) {
  const world = await start({ data: { [id]: data }, following: [{ subject: id, title: shows.find((s) => s.id === id).title }], ...options });
  options?.before?.(world);
  await world.tap(`订阅 ${shows.find((s) => s.id === id).title}`);
  return Object.assign(world, { added: world.sent("addAni").at(-1)?.body });
}
const only = (data, source, names, change = (item) => item) => ({ ...data, groups: { anibt: [], ag: [], mikan: [],
  [source]: data.groups[source].filter((g) => names.includes(g.name)).map((g) => ({ ...g, items: g.items.map(change).filter(Boolean) })) } });
const TRADITIONAL = (item) => /繁/.test(item.title) && !/[简簡]/.test(item.title) ? item : null;

const range = (from, to) => Array.from({ length: to - from + 1 }, (_, i) => from + i);
const weeks = (first, n) => Date.parse(first) + n * 7 * DAY;
const date = (at) => new Date(at).toISOString().slice(0, 10);
const release = (number, at) => ({ title: `[组] 番 - ${String(number).padStart(2, "0")} [1080p][简体]`, publishedAt: date(at) + " 10:00:00" });
/** A show with an episode a week that Bangumi counts by `sorts`, and one group: its numbers and the week each came out in. */
const weekly = (first, sorts, numbers, delay = 1, more = () => ({})) => ({ ...box, draft: { ...box.draft, totalEpisodeNumber: sorts.length },
  chapters: { total: sorts.length, data: sorts.map((sort, i) => ({ ep: i + 1, sort, airdate: date(weeks(first, i)), ...more(i) })) },
  groups: { ag: [], mikan: [], anibt: [{ ...box.groups.anibt[0], items: numbers.map(([number, week]) => release(number, weeks(first, week) + delay * DAY)) }] } });
const withTotal = (eps) => [{ ...box.show, eps }];
const UNCLEAR = "集数对不上，暂时不能自动下载";

const checks = {
  // ---- Choosing a group

  async "the newest simplified group that counts from 1, and no source asked in vain"() {
    const { added, sent, calls, list, toasts } = await subscribe(548156, box);
    assert.deepEqual([added.subgroup, added.type, added.offset, added.title, added.season, added.enable], ["绿茶字幕组", "ani-bt", 0, "青之箱 (2024)", 2, true]);
    assert.deepEqual(sent("rssSource/groups").map((c) => c.body.source), ["anibt"]);
    // Everything ani-rss gave comes back: a missing field would break its whole list.
    assert.deepEqual(Object.keys(box.draft).filter((key) => !(key in added)), []);
    assert(calls.findIndex((c) => c.name === "previewAni") < calls.findIndex((c) => c.name === "addAni"));
    assert(sent("rssToAni")[0].timeout > 44 && sent("previewAni")[0].timeout > 36, "both are slow on a busy Mac");
    assert.deepEqual([list.length, toasts], [1, []]);
  },
  async "numbers that go on from the last season become the subject's own"() {
    const { added } = await subscribe(548156, only(box, "anibt", ["LoliHouse"])); // 26–36
    assert.deepEqual([added.offset, added.currentEpisodeNumber], [-25, 11]);
    const world = await subscribe(568244, only(herb, "anibt", ["Nix-Raws"])); // S01E49 …, without 52 and 54
    assert.equal(world.added.offset, -48);
    assert.match(world.toasts[0], /第 4、6 集暂时没有资源/);
  },
  async "a group that starts late is read by its dates, and refused when they don't settle it"() {
    const day = (n) => new Date(Date.parse("2026-07-03") + n * 7 * 1440 * MINUTE).toISOString().slice(0, 10);
    const chapters = { total: 24, data: Array.from({ length: 24 }, (_, i) => ({ ep: i + 1, sort: i + 13, airdate: day(i) })) };
    const group = (at) => ({ ...only(box, "anibt", ["LoliHouse"]), chapters, groups: { ag: [], mikan: [], anibt: [{ ...box.groups.anibt[0],
      items: [13, 14, 15].map((n) => ({ title: `[组] 番 - ${n} [1080p][简体]`, publishedAt: at(n) + " 20:00:00" })) }] } });
    assert.equal((await subscribe(548156, group((n) => day(n - 13)))).added.offset, -12); // out before episode 13 was on air
    const late = await subscribe(548156, group((n) => day(n)));
    assert.equal(late.added, undefined);
    assert(late.has("集数对不上，暂时不能自动下载"));
  },
  async "without Bangumi's chapters only groups that count from 1 are used"() {
    const before = (world) => { world.chapters = false; };
    assert.equal((await subscribe(548156, box, { before })).added.offset, 0);
    const { added, has } = await subscribe(548156, only(box, "anibt", ["LoliHouse"]), { before });
    assert(!added && has("集数对不上，暂时不能自动下载"));
  },
  async "seasons mixed in one feed are not mistaken for this one"() {
    const mixed = only(box, "anibt", ["LoliHouse"]);
    mixed.groups.anibt[0].items.push({ title: "[LoliHouse] 青箱 / Ao no Hako - 01 [WebRip 1080p][简繁内封字幕]", publishedAt: "2024-10-05 00:00:00" });
    assert(!(await subscribe(548156, mixed)).added);
  },
  async "「Ranma 1-2」 is a title, not a pack"() {
    const { added, sent } = await subscribe(637802, ranma);
    assert.deepEqual([added.subgroup, added.offset, added.currentEpisodeNumber, sent("previewAni").length], ["ToonsHub", 0, 12, 1]);
  },
  async "a group without gaps beats one with gaps, and gaps are named"() {
    const { added, toasts } = await subscribe(701779, gaps);
    assert.equal(added.subgroup, "ToonsHub"); // lacks 4; geckyzz lacks 2, 3 and 10
    assert.deepEqual(toasts, ["已订阅「マゼンチュ」，可能没有中文字幕，第 4 集暂时没有资源"]);
  },
  async "one dead feed costs one group, two the whole source"() {
    const { rss } = box.groups.anibt[0];
    const one = await subscribe(548156, box, { before: (w) => { w.deadFeed = rss; } });
    assert.deepEqual([one.added.type, one.added.url !== rss, one.sent("previewAni").length], ["ani-bt", true, 2]);
    const all = await subscribe(548156, box, { before: (w) => { w.deadFeed = "https://anibt.net/"; } });
    assert.deepEqual([all.added.type, all.sent("previewAni").length, all.sent("rssToAni").length], ["anime-garden", 3, 1]);
  },
  async "simplified from another source comes before traditional"() {
    const data = { ...box, groups: { ...only(box, "anibt", ["今晚月色真美"], TRADITIONAL).groups, ag: box.groups.ag } };
    const { added } = await subscribe(548156, data);
    assert.equal(added.type, "anime-garden");
    assert(new RegExp(added.match[0]).test("简体"));
    const traditional = await subscribe(548156, only(box, "anibt", ["今晚月色真美"], TRADITIONAL));
    assert.deepEqual(traditional.added.match, ["1080"]);
    assert.match(traditional.toasts[0], /暂时只有繁体字幕/);
  },
  async "Mikan is found by name and checked by subject"() {
    const { added, sent } = await subscribe(548156, only(box, "mikan", ["绿茶字幕组"]));
    assert.equal(sent("rssSource/list")[0].body.text, "青之箱");
    assert.deepEqual([added.type, new URL(added.url).hostname], ["mikan", "mikanani.me"]);
  },
  async "a pack only"() {
    const { added, has, find } = await subscribe(661692, pack);
    assert(!added && has("只有整季合集，暂不支持") && find("订阅 愚者之夜"));
  },
  async "AniBT's limit is respected for a minute"() {
    const world = await subscribe(548156, box, { before: (w) => { w.down.set("anibt", "url: https://anibt.net/api/anime/groups?bgmId=548156, status: 429"); } });
    assert.equal(world.added.type, "anime-garden");
    world.data[568244] = herb;
    world.following.push({ subject: 568244, title: "" });
    world.down.clear();
    await world.open();
    const asked = () => world.sent("rssSource/groups").filter((c) => c.body.source === "anibt").length;
    await world.tap("订阅 药屋少女的呢喃 第三季");
    assert.deepEqual([asked(), world.list.length], [1, 2]);
    world.data[637802] = ranma;
    world.following.push({ subject: 637802, title: "" });
    await world.pass(MINUTE);
    await world.open();
    await world.tap("订阅 乱马1/2 第三季");
    assert.equal(asked(), 2);
  },
  async "nothing reachable, nothing there, not on air yet"() {
    const down = await subscribe(548156, box, { before: (w) => ["anibt", "ag", "mikan"].forEach((s) => w.down.set(s, "timeout")) });
    assert(down.has("暂时连不上资源网站，请稍后再试"));
    const none = { ...box, groups: { anibt: [], ag: [], mikan: [] } };
    assert((await subscribe(548156, none)).has("暂时没有可用的资源"));
    const schedule = [{ ...box.show, airings: [{ at: "2027-01-04T15:00Z", episode: 1 }] }];
    assert((await subscribe(548156, none, { schedule })).has("还没开播，播出后再来订阅"));
  },
  async "of a long runner only the newest"() {
    const chapters = { total: 1225, data: Array.from({ length: 1225 }, (_, i) => ({ ep: i + 1, sort: i + 1, airdate: "2020-01-01" })) };
    const items = Array.from({ length: 40 }, (_, i) => ({ title: `[组] 柯南 - ${1186 + i} [1080P][简体]`, publishedAt: "2026-12-20 10:00:00" }));
    // Stopped 21 episodes ago, but put something out later than the other.
    const stopped = { ...box.groups.anibt[1], lastUpdatedAt: "2026-12-24 01:00:00", items: [{ title: "[停更组] 柯南 - 1204 [1080P][简体]", publishedAt: "2026-12-24 01:00:00" }] };
    const { added, toasts } = await subscribe(548156, { ...box, chapters, groups: { anibt: [stopped, { ...box.groups.anibt[0], items }], ag: [], mikan: [] } });
    assert.deepEqual([added.subgroup, added.notDownload.length, added.notDownload.at(-1)], ["绿茶字幕组", 39, 1224]);
    assert.equal(toasts[0], "已订阅「青之箱 第二季」，从第 1225 集开始下载");
  },

  // ---- Numbering

  async "a season that Bangumi counts from 0"() {
    // 373247 as api.bgm.tv has it: ep 1–13 are sort 0–12, every week from 2023-07-02.
    const first = "2023-07-02";
    const press = (numbers, options, delay) => subscribe(548156, weekly(first, range(0, 12), numbers, delay), { schedule: withTotal(13), now: weeks(first, 13), ...options });
    const fromZero = range(0, 12).map((n) => [n, n]);
    for (const [numbers, offset] of [[fromZero, 1], [range(1, 13).map((n) => [n, n - 1]), 0]]) {
      const world = await press(numbers);
      assert.deepEqual([world.added.offset, world.added.currentEpisodeNumber], [offset, 13]);
      world.round();
      assert.deepEqual([world.got, world.list[0].enable], [range(1, 13), false]);
    }
    // Without its 00 it could as well be a group that counts from 1 and is a week late. If it is a week early, its 01 even
    // comes out on the day of ep 1, although it is ep 2.
    for (const delay of [1, -6]) assert((await press(fromZero.slice(1), {}, delay)).has(UNCLEAR));
    // Neither 00 nor 13 so far, and nobody knows whether 13 is the last.
    assert((await press(range(1, 13).map((n) => [n, n - 1]), { now: weeks(first, 8) })).has(UNCLEAR));
    assert((await press(range(1, 13).map((n) => [n, n - 1]), { schedule: withTotal(null) })).has(UNCLEAR));
    assert((await press(fromZero, { before: (w) => { w.chapters = false; } })).has(UNCLEAR));
  },
  async "a special numbered 0 and a stray 13 don't end a show before its last episode"() {
    const first = "2026-07-04", numbers = [[0, 1], [13, 6], ...range(1, 12).map((n) => [n, n - 1])];
    const world = await subscribe(548156, weekly(first, range(1, 12), numbers), { schedule: withTotal(12), now: weeks(first, 2) + 2 * DAY });
    assert.equal(world.added.offset, 0);
    for (const week of range(2, 11)) {
      assert(world.list[0].enable, `stopped before episode ${week + 1}`);
      world.now = weeks(first, week) + 2 * DAY;
      world.round();
    }
    assert.deepEqual([world.got, world.list[0].enable], [range(1, 12), false]);
    world.files = range(1, 13).map((n) => file(`青之箱 (2024)/Season 2/[组] 青之箱 S02E${String(n).padStart(2, "0")}.mkv`));
    await world.open();
    assert(world.has("已下完") && world.has("第 1 集，后面还有 11 集"), "13 is no episode of this show");
  },
  async "a 00 that may be the first episode or a special"() {
    const first = "2026-07-04", inTurn = range(1, 12).map((n) => [n, n - 1]), fromZero = range(0, 11).map((n) => [n, n]);
    const press = (numbers, week, delay) => subscribe(548156, weekly(first, range(1, 12), numbers, delay), { schedule: withTotal(12), now: weeks(first, week) + 2 * DAY });
    // The group counts from 0: six days early its 01 comes out right after ep 1, although it is ep 2.
    for (const [numbers, week, delay] of [[fromZero, 12, -6], [fromZero, 5, -6], [fromZero, 5, 1], [fromZero, 0, 1], [fromZero.filter(([n]) => n !== 1), 5, 1],
      [[[0, -1], ...inTurn], 5, 1], [[[0, 0], ...inTurn], 5, 1]]) {
      const world = await press(numbers, week, delay);
      assert(!world.added && world.has(UNCLEAR));
    }
    // A special: three weeks before 01, two weeks after it, or there with all twelve.
    for (const [numbers, week] of [[[[0, -3], ...inTurn], 5], [[[0, 2], ...inTurn], 5], [[[0, -1], ...inTurn], 12]]) assert.equal((await press(numbers, week)).added.offset, 0);
  },
  async "both halves of a season on one page are not taken for the second"() {
    const first = "2026-10-03", spring = range(1, 12).map((n) => [n, n - 27]);
    for (const last of [13, 14]) {
      const data = weekly(first, range(13, 24), [...spring, ...range(13, last).map((n) => [n, n - 13])]);
      const world = await subscribe(548156, data, { schedule: withTotal(12), now: weeks(first, last - 13) + 2 * DAY });
      assert(!world.added && world.has(UNCLEAR));
    }
  },
  async "a page that goes on well beyond the show is not used"() {
    for (const beyond of [[13, 14, 15], [25, 26]]) {
      const { added, has } = await subscribe(548156, weekly("2026-07-04", range(1, 12), [...range(1, 12), ...beyond].map((n, i) => [n, i])), { schedule: withTotal(12) });
      assert(!added && has(UNCLEAR));
    }
  },
  async "a recap that Bangumi counts as 6.5"() {
    const first = "2026-07-04", sorts = [...range(1, 6), 6.5, ...range(7, 11)], press = (numbers) => subscribe(548156, weekly(first, sorts, numbers), { schedule: withTotal(12) });
    assert((await press(range(1, 11).map((n) => [n, n > 6 ? n : n - 1]))).has(UNCLEAR), "its 07 is ep 8, its 06 is ep 6");
    assert.equal((await press(range(1, 12).map((n) => [n, n - 1]))).added.offset, 0);
  },
  async "a season that comes out before the dates Bangumi has"() {
    const first = "2026-10-03", inTurn = range(1, 12).map((n) => [n, n - 1]), twoAtOnce = range(1, 12).map((n) => [n, Math.max(0, n - 2)]);
    const press = (numbers, delay, days, more) => subscribe(548156, weekly(first, range(1, 12), numbers, delay, more), { schedule: withTotal(12), now: weeks(first, 0) + days * DAY });
    const early = (days) => (i) => ({ out: weeks(first, i) - days * DAY + DAY / 2 });
    const offset = async (...given) => { const { added, has } = await press(...given); assert(added || has(UNCLEAR)); return added?.offset; };
    // A day like 511936: nothing else to look at.
    for (const day of [37, 42, 78]) assert.equal(await offset(inTurn, -1, day), 0);
    // Six days, a week like 412008; the first two episodes on one day like 456078.
    for (const [numbers, delay] of [[inTurn, -6], [inTurn, -7], [twoAtOnce, 1]]) {
      const { added } = await press(numbers, delay, 37, early(7));
      assert.deepEqual([added.offset, added.currentEpisodeNumber], [0, 7], "people talk about 07, which is not on air yet");
      assert.equal(await offset(numbers, delay, 37), undefined, "nobody has seen ep 7");
      assert.equal(await offset(numbers, delay, 42, early(7)), undefined, "on air: everybody has seen ep 7");
      // The last one was on air on day 77. If the numbers were one too high, 13 would have come by now.
      assert.deepEqual([await offset(numbers, delay, 78, early(7)), await offset(numbers, delay, 80, early(7))], [undefined, 0]);
    }
    // Some talk about 07 before anyone has seen it: a few, less than half as many as usual, or few because there are never many.
    for (const [chatter, talk] of [[3, 100], [40, 100], [4, 6]]) assert.equal(await offset(inTurn, -6, 37, (i) => ({ chatter: i === 6 ? chatter : 0, talk })), undefined);
    // Its first episode a week ahead, and nothing to compare the talk with.
    assert.equal(await offset(inTurn, -6, -3, early(7)), undefined);
    // 05 with only four before it: a cinema may have shown the first ones. 07 for more than two days, so a slow group's 06 could be behind it.
    // Everything out at once somewhere else: talk proves nothing.
    assert.deepEqual([await offset(inTurn, -6, 23, early(7)), await offset(inTurn, -6, 39, early(7)), await offset(inTurn, -6, 37, () => ({ chatter: 20 }))], [undefined, undefined, undefined]);
    assert.equal(await offset(inTurn, -6, 72, () => ({ chatter: 20 })), undefined, "and the last one has no next to tell");
    // Every number twice, a week apart: two sites, or two ways of counting.
    const twice = [...inTurn, ...inTurn.map(([n, week]) => [n, week + 1])];
    assert.deepEqual([await offset(twice, -6, 37, early(7)), await offset(twice, -6, 90, early(7))], [undefined, undefined]);
    // Once it took nine days longer than usual: it gets as long for a 13.
    const slow = inTurn.map(([n, week]) => [n, n === 5 ? week + 9 / 7 : week]);
    assert.deepEqual([await offset(slow, -6, 80, early(7)), await offset(slow, -6, 90, early(7))], [undefined, 0]);
    // A week without an episode is not the group's fault.
    const pause = (i) => ({ ...early(7)(i + (i > 5)), airdate: date(weeks(first, i + (i > 5))) }), paused = inTurn.map(([n, week]) => [n, week + (n > 6)]);
    assert.deepEqual([await offset(paused, -6, 44, pause), await offset(paused, -6, 87, pause)], [0, 0]);
    // 4–8 three weeks early are rather 1–5 of a group that counts on from three earlier ones, whatever people talk about.
    assert.equal(await offset(range(4, 8).map((n) => [n, n - 4]), 1, 30, early(21)), undefined);
  },
  async "a group whose numbers are all one too high is never used"() {
    const first = "2026-07-04", at = (days) => ({ schedule: withTotal(12), now: weeks(first, 0) + days * DAY });
    const refuses = async (numbers, delay, days, more) => {
      const { added, has } = await subscribe(548156, weekly(first, range(1, 12), numbers, delay, more), at(days));
      assert(!added && (has(UNCLEAR) || has("暂时没有可用的资源")), `day ${days}, ${delay} days behind`);
    };
    const hour = range(1, 13).map((n) => [n, Math.max(0, n - 2)]), ahead = range(1, 13).map((n) => [n, n - 2]);
    const days = [...range(-7, 8), ...range(38, 54), ...range(68, 92)].map((day) => day + 0.5); // the weeks in between are all alike
    // An hour-long first episode counted as 01 and 02, or something shown a week ahead counted as 01. While it runs and after it, also with a week without an episode in the middle.
    for (const numbers of [hour, ahead]) for (const delay of [1, 4]) for (const day of days) {
      await refuses(numbers, delay, day);
      await refuses(numbers.map(([n, week]) => [n, week + (n > 7)]), delay, day, (i) => ({ airdate: date(weeks(first, i + (i > 5))) }));
    }
    // The same in a show that does come out early.
    for (const lead of [3, 7]) for (const numbers of [hour, ahead]) for (const lag of [1, 2.5, 4]) for (const day of days)
      await refuses(numbers, lag - lead, day, (i) => ({ out: weeks(first, i) - lead * DAY + DAY / 2 }));
    // The group gave up after its 08, which is ep 7.
    for (const day of days) await refuses(hour.slice(0, 8), 1, day);
    // The last episode was put off for a week, which Bangumi doesn't know: no 13 yet, but no talk about ep 12 either.
    for (const day of range(78, 83)) await refuses(hour.slice(0, 12), 1, day, (i) => i === 11 ? { out: weeks(first, 12) } : {});
    // Six days behind it looks as if it were in time. Its 13 tells.
    await refuses(hour, 6, 95);
    // A 13 from before the last episode is something else.
    assert.equal((await subscribe(548156, weekly(first, range(1, 12), [[13, 6], ...range(1, 12).map((n) => [n, n - 1])]), at(80))).added.offset, 0);
  },
  async "a group with two ways of counting on one page is never used"() {
    // Like 584847: one site's version by Bangumi's numbers, another's one too high, both on the same day. The right one is newer.
    const first = "2026-07-04";
    const both = (sorts, less) => sorts.flatMap((sort, week) => [...(week < sorts.length - less ? [[sort + 1, week]] : []), [sort, week]]);
    // Also when the wrong one stopped before the end, so that no number is left over.
    for (const [sorts, less] of [[range(14, 24), 0], [range(14, 24), 1], [range(1, 12), 0], [range(1, 12), 1]]) for (const day of range(2, 95)) {
      const numbers = both(sorts, less);
      const { added, has } = await subscribe(548156, weekly(first, sorts, numbers), { schedule: withTotal(sorts.length), now: weeks(first, 0) + (day + 0.5) * DAY });
      assert(!added && has(UNCLEAR), `day ${day}, from ${sorts[0]}`);
    }
  },
  async "a long runner's next episode, which Bangumi didn't list yet"() {
    const first = "2003-07-05", world = await subscribe(548156, weekly(first, range(1, 1225), range(1221, 1225).map((n) => [n, n - 1])),
      { schedule: withTotal(null), now: weeks(first, 1224) + 2 * DAY });
    world.round();
    world.data[548156].groups.anibt[0].items.push(release(1226, weeks(first, 1225) + DAY));
    world.now += 7 * DAY;
    world.round();
    assert.deepEqual([world.got, world.list[0].enable], [[1225, 1226], true]);
    world.files = [file("青之箱 (2024)/Season 2/[组] 青之箱 S02E1226.mkv")];
    await world.open();
    assert(world.find("播放 青之箱 第二季 第 1226 集"));
  },
  async "twelve episodes that become thirteen"() {
    const first = "2026-09-26", all = weekly(first, range(1, 12), range(1, 13).map((n) => [n, n - 1]));
    const begin = () => subscribe(548156, copy(all), { schedule: withTotal(12), now: weeks(first, 4) + 2 * DAY });
    const at = (world, week) => { world.now = weeks(first, week) + 2 * DAY; world.round(); };
    const done = await begin();
    at(done, 11);
    assert.deepEqual([done.got, done.list[0].enable], [range(1, 12), false]);
    done.schedule = withTotal(13);
    at(done, 12);
    await done.open();
    assert.deepEqual([done.list[0].totalEpisodeNumber, done.list[0].enable], [13, true]);
    done.round();
    assert.deepEqual([done.got, done.list[0].enable], [range(1, 13), false]);
    const calls = done.sent("setAni").length;
    await done.open();
    assert.equal(done.sent("setAni").length, calls, "told once");

    // Paused by the user: stays so, and has the thirteenth once he goes on.
    const paused = await begin();
    paused.round();
    await paused.tap("青之箱 第二季");
    await paused.tap("暂停");
    paused.schedule = withTotal(13);
    at(paused, 12);
    await paused.open();
    assert.deepEqual([paused.list[0].totalEpisodeNumber, paused.list[0].enable, "enable" in paused.sent("setAni")[0].body], [13, false, false]);
    await paused.tap("青之箱 第二季");
    await paused.tap("继续");
    paused.round();
    assert.deepEqual(paused.got, range(1, 13));

    // Bangumi lists ten of twelve: nobody knows yet how many there will be.
    const unsure = copy(all);
    unsure.chapters = { total: 10, data: unsure.chapters.data.slice(0, 10) };
    const { added } = await subscribe(548156, unsure, { schedule: withTotal(12), now: weeks(first, 4) + 2 * DAY });
    assert.deepEqual([0, 13].map((n) => added.exclude.some((rule) => new RegExp(rule).test(release(n, 0).title))), [true, false]);
  },
  async "the rule for numbers that aren't the show's reads titles like ani-rss does"() {
    const real = [box, herb, ranma, gaps].flatMap((d) => Object.values(d.groups).flat()).flatMap((g) => g.items.map((item) => item.title));
    const titles = [...real, "[组] 番 - 00 [1080p]", "【组】[番][00][1080P]", "[组] 番 - S01E00v2 [1080p]", "[组] 番 第13话 [1080p]", "【组】【番】【13】【1080P】", "[组] 番 [12(37)][1080p]",
      "[TOC] 番 13 [1080P]", "[TOC] 番 12 [1080P]", "六四位元字幕组★番★13★1080P", "[组] 番 - 05 [1234ABE0]", "[组] 番 - 00 [1234ABE5]", "[组] 番 E00 - 05 [1080p]", "[组] 番 - 100 [1080p]"];
    for (const [data, from] of [[box, 1], [only(box, "anibt", ["LoliHouse"]), 26]]) {
      const rule = new RegExp((await subscribe(548156, data)).added.exclude.at(-1));
      for (const title of titles.filter((one) => numberIn(one) !== null)) assert.equal(rule.test(title), numberIn(title) < from || numberIn(title) > from + 11, title);
    }
  },

  // ---- Subscribing

  async "watched episodes and those already here are not downloaded"() {
    const files = [file("青之箱 (2024)/Season 2/[组] 青之箱 S02E04.mkv")], settings = { folders: { "青之箱 (2024)/Season 2": { subject: 548156, title: "" } } };
    const { added } = await subscribe(548156, box, { watched: { 548156: [1, 2] }, files, settings });
    assert.deepEqual([added.title, added.notDownload], ["青之箱 (2024)", [1, 2, 4]]);
    // What was watched is no gap either.
    assert.deepEqual((await subscribe(568244, only(herb, "anibt", ["Nix-Raws"]), { watched: { 568244: [4, 6] } })).toasts, []);
  },
  async "two subjects never share a folder, subscribed together or one after the other"() {
    const part2 = { ...airing(548156, "青之箱 第二季 第2部分") }, first = { ...box.draft, id: "first", bgmUrl: "https://bgm.tv/subject/111", enable: true };
    const schedule = [part2, airing(111, "青之箱 第二季")], old = file("青之箱 (2024)/Season 2/[组] 青之箱 S02E01.mkv");
    const press = async (world) => { await world.tap("订阅 青之箱 第二季 第2部分"); return world.sent("addAni")[0].body; };
    const start2 = (options) => start({ data: { 548156: box, 111: box }, schedule, files: [old], following: [{ subject: 548156, title: "" }], ...options });

    const both = await start2({ list: [first] });
    assert.equal((await press(both)).title, "青之箱 第二季 第2部分");
    assert.equal(both.list.length, 2);

    const later = await start2({ list: [first] });
    await later.tap("青之箱 第二季");
    await later.tap("退订");
    assert.deepEqual([later.list.length, later.sent("deleteAni")[0].query], [0, undefined]);
    const added = await press(later);
    assert.deepEqual([added.title, added.notDownload], ["青之箱 第二季 第2部分", []]);
    assert(!later.section("可以看了"), "the old file belongs to the first subject");
    // Back to the first: its folder and what is in it.
    await later.tap("其他正在播出的番");
    await later.tap("订阅 青之箱 第二季");
    const again = later.sent("addAni").at(-1).body;
    assert.deepEqual([again.title, again.notDownload], ["青之箱 (2024)", [1]]);

    // Both natural names taken, and too long to tell apart: the subject's number stays at the end.
    const long = "很长的名字".repeat(20), taken = [first, { ...first, id: "second", title: long.slice(0, 50), bgmUrl: "https://bgm.tv/subject/222" }];
    const crowded = await start2({ list: taken, schedule: [{ ...part2, title: long }] });
    await crowded.tap(`订阅 ${long}`);
    assert.equal(crowded.list[2].title, `${long.slice(0, 40)} 548156`);

    // Nobody remembers whose these files are.
    assert.equal((await press(await start2())).title, "青之箱 第二季 第2部分");
    // A folder that was someone else's shows nothing, whatever the list says.
    const foreign = await start2({ list: [{ ...first, bgmUrl: "https://bgm.tv/subject/548156" }], settings: { folders: { "青之箱 (2024)/Season 2": { subject: 111, title: "" } } } });
    assert(!foreign.section("可以看了") && foreign.section("已订阅"));
  },
  async "nothing incomplete is ever added, and a broken list is repaired"() {
    const { releaseDate, ...draft } = box.draft;
    const incomplete = await subscribe(548156, { ...box, draft });
    assert(!incomplete.added && incomplete.has("暂时读不到这部番的资料，请稍后再试"));
    assert(!(await subscribe(548156, { ...box, draft: { ...box.draft, ova: true } })).added);

    const refused = await subscribe(548156, box, { before: (w) => { w.refuses = true; } });
    assert(refused.has("没有添加成功，请稍后再试"));
    assert.deepEqual([refused.list, refused.sent("deleteAni")[0].body], [[], [null]]);
    const broken = await start({ list: [{ ...box.draft, enable: true }, {}] });
    assert(broken.has("1 部番有新集就自动下载"));
  },
  async "the page is left while a show is being subscribed"() {
    const world = await start({ data: { 548156: box }, following: [{ subject: 548156, title: "" }] });
    const tap = world.tap("订阅 青之箱 第二季");
    world.leave();
    await tap;
    assert.equal(world.list.length, 1);
    await world.open();
    assert(world.section("已订阅") && !world.section("在追，还没订阅"));
  },

  // ---- The page

  async "before it is ready"() {
    const page = (status) => start({ status });
    const none = await page({ state: "none", own: false, notice: "你开着网络加速工具，下载番剧会消耗它的流量。" });
    assert(none.has("要下载约 115 MB") && none.has("网络加速工具"));
    await none.tap("开始使用");
    await none.tap("我已经有 ani-rss");
    assert.deepEqual([none.acts.map(([name]) => name), none.calls], [["install", "connect"], []]);

    const loading = await page({ state: "installing", done: 65, total: 115 });
    assert(loading.has("已下载 65 MB，共 115 MB"));
    assert.equal(loading.all((p) => p.type === "progress")[0].value, 65 / 115);
    assert((await page({ state: "installing" })).has("马上开始下载"));
    for (const status of [{ state: "installing", done: 115, total: 115 }, { state: "starting" }]) assert((await page(status)).has("快好了"));

    const failed = await page({ state: "failed", done: 30, total: 115, message: "下载没完成" });
    assert(failed.has("下载没完成"));
    await failed.tap("再试一次");
    const stopped = await page({ state: "failed", done: 115, total: 115, message: "下载组件没有启动" });
    await stopped.tap("重新启动");
    assert.deepEqual([failed, stopped].map((w) => w.acts.length + w.all((p) => p.type === "button").length), [2, 2]);
  },
  async "nothing subscribed, not signed in"() {
    const world = await start();
    assert(world.has("订阅以后，新一集出来就自动下载") && world.find("订阅 青之箱 第二季") && !world.find("现在就检查新集"));
    await world.tap("其他正在播出的番");
    assert(!world.find("订阅 青之箱 第二季"));
  },
  async "a file that was numbered because its name was taken"() {
    const path = (n, more = "") => `青之箱 (2024)/Season 2/[组] 青之箱 S02E${n}${more}.mkv`;
    const files = [file(path("05", " (2)")), file(path("06"), 3), file(path("06", " (2)"), 2), file(path("07"), 1), file(path("07", " (2)"), 2), file(path("08", " (2) x"))];
    const world = await start({ list: [{ ...box.draft, enable: true }], files });
    assert(world.has("第 5 集，后面还有 2 集"));
    // Of two files for one episode the newer one, whichever has the number.
    for (const [seen, episode, newer] of [[[], 5, files[0]], [[5], 6, files[2]], [[5, 6], 7, files[3]]]) {
      world.watched[548156] = seen;
      await world.open();
      await world.tap(`播放 青之箱 第二季 第 ${episode} 集`);
      assert.equal(world.acts.at(-1)[1].path, newer.path);
    }
  },
  async "shows that are ready, by what finished last"() {
    const [a, b] = [{ ...box.draft, id: "a", enable: true }, { ...herb.draft, id: "b", enable: true }];
    const files = [file("青之箱 (2024)/Season 2/[组] 青之箱 S02E06.mkv", 5), file("青之箱 (2024)/Season 2/[组] 青之箱 S02E07.mkv", 4), file("青之箱 (2024)/Season 2/[组] 青之箱 S02E05.mkv", 6),
      file("青之箱 (2024)/Season 1/[组] 青之箱 S01E09.mkv"), // another season in the same folder
      file("药屋少女的呢喃 (2023)/Season 3/[豌豆字幕组] 药屋少女的呢喃 S03E02.mp4", 1), file("药屋少女的呢喃 (2023)/Season 3/[豌豆字幕组][药屋少女][03][1080P].mp4", 0), // not renamed yet
      file("别的/视频.mkv")];
    const world = await start({ list: [a, b], files, watched: { 548156: [5] } });
    const rows = () => world.all((p) => p.label?.startsWith("播放 "), world.section("可以看了")).map((p) => p.label);
    assert.deepEqual(rows(), ["播放 药屋少女的呢喃 第三季 第 2 集", "播放 青之箱 第二季 第 6 集"]);
    assert(world.has("第 6 集，后面还有 1 集"));
    await world.tap("播放 青之箱 第二季 第 6 集");
    assert.deepEqual(world.acts, [["play", { path: files[0].path, subject: 548156, title: "青之箱", season: 2, episode: 6 }]]);
    world.watched[548156] = [5, 6, 7];
    await world.open();
    assert.deepEqual(rows(), ["播放 药屋少女的呢喃 第三季 第 2 集"]);
    // Watched elsewhere since: skipped from now on, but only what isn't here already. A pause pressed meanwhile stands.
    world.watched[548156].push(8);
    await world.open();
    assert.deepEqual(world.list[0].notDownload, [8]);
    assert(!("enable" in world.sent("setAni")[0].body));
  },
  async "downloads are followed while the page is open, until the file has its name"() {
    const folder = "青之箱 (2024)/Season 2", raw = "[绿茶字幕组] Ao no Hako S2 [08].mkv", named = "[绿茶字幕组] 青之箱 S02E08.mkv";
    const world = await start({ list: [{ ...box.draft, enable: true }], tasks: [task(folder, named, 62.4)] });
    assert(world.has("62%") && world.has("第 8 集 · 471 MB"));
    world.tasks = [task(folder, named, 80)];
    await world.pass(3000);
    assert(world.has("80%"));
    // Finished, but still under the name it was published with.
    Object.assign(world, { tasks: [task(folder, named, 100)], files: [file(`${folder}/${raw}`)] });
    await world.pass(3000);
    assert(!world.section("正在下载") && !world.section("可以看了") && !world.problem);
    Object.assign(world, { tasks: [task(folder, named, 100, { name: named + " " })], files: [file(`${folder}/${named}`)] });
    await world.pass(6000);
    assert(world.section("可以看了"));
    world.leave();
    await world.pass(MINUTE);
    const calls = world.calls.length;
    await world.pass(60 * MINUTE);
    assert.equal(world.calls.length, calls, "nothing runs after the page was left");
  },
  async "a download nobody shares, and one without a size"() {
    const world = await start({ list: [{ ...box.draft, enable: true }], tasks: [task("青之箱 (2024)/Season 2", "a".repeat(40), 0, { size: 0 })] });
    assert(world.has("正在找资源"));
    await world.pass(11 * MINUTE);
    assert(world.has("暂时没有人分享，会继续试"));
    world.tasks = Array.from({ length: 12 }, (_, i) => task("青之箱 (2024)/Season 2", `[组] 青之箱 S02E${10 + i}.mkv`, 0, { status: i > 4 ? 3 : 4 }));
    await world.pass(11 * MINUTE);
    assert.equal(world.all((p) => p.text?.includes("排队中")).length, 3);
    assert(world.has("还有 4 集在排队"));
  },
  async "running, paused, about to end, done, and complete but for a gap"() {
    const ani = (n, more) => ({ ...box.draft, id: `s${n}`, title: `番${n}`, season: 1, bgmUrl: `https://bgm.tv/subject/${n}`, enable: false, currentEpisodeNumber: 12, ...more });
    const have = (n, numbers) => numbers.map((e) => file(`番${n}/Season 1/[组] 番${n} S01E${String(e).padStart(2, "0")}.mkv`));
    const twelve = Array.from({ length: 12 }, (_, i) => i + 1);
    const list = [ani(1), ani(2, { currentEpisodeNumber: 3 }), ani(3), ani(4, { enable: true, currentEpisodeNumber: 11 }), ani(5, { currentEpisodeNumber: 0, notDownload: [0, ...twelve] })];
    const world = await start({ list, tasks: [task("番3/Season 1", "[组] 番3 S01E12.mkv", 50)], files: [...have(3, twelve.slice(0, 11)), ...have(4, twelve.filter((e) => e !== 5))], watched: {} });
    const badge = (n) => world.all((p) => p.type === "poster" && p.label === `番${n}`)[0].badge;
    assert.deepEqual([1, 2, 3, 4, 5].map(badge), ["已下完", "已暂停", undefined, undefined, "已下完"]);
    assert(world.has("共 12 集，还缺 1 集"));
    assert.deepEqual(world.all((p) => p.type === "poster" && p.onTap).map((p) => p.label), ["番3", "番4", "番2", "番1", "番5"]);
    await world.tap("番1");
    assert(world.find("退订") && !world.find("继续") && !world.find("暂停"));
    await world.tap("番2");
    await world.tap("继续"); // ani-rss is busy and refuses to look at once: no error
    assert.deepEqual([world.problem, world.list[1].enable], [null, true]);
    await world.tap("番4");
    await world.tap("暂停");
    assert.equal(world.list[3].enable, false);
  },
  async "a finished season that is paused before anything is here"() {
    const first = "2026-09-26", data = weekly(first, range(1, 12), range(1, 13).map((n) => [n, n - 1])), name = "青之箱 第二季";
    const begin = () => subscribe(548156, copy(data), { schedule: withTotal(12), now: weeks(first, 11) + 2 * DAY });
    const press = async (world, button) => { if (!world.find(button)) await world.tap(name); await world.tap(button); };
    const world = await begin(), { id } = world.list[0];
    assert.equal(world.added.currentEpisodeNumber, 12);
    await press(world, "暂停");
    assert(world.has("已暂停") && !world.has("已下完"));
    world.schedule = withTotal(13);
    world.now += 7 * DAY;
    await world.open();
    assert.deepEqual([world.list[0].totalEpisodeNumber, world.list[0].enable, world.settings.paused], [13, false, [id]]);
    await press(world, "继续");
    assert.deepEqual([world.list[0].enable, world.settings.paused], [true, []]);
    world.round();
    await world.open();
    assert.deepEqual([world.got, world.has("已下完")], [range(1, 13), true]);

    // Noted only once it worked, and forgotten when it was switched on elsewhere or is gone.
    const other = await begin();
    other.down.set("batchEnable", "timeout");
    await press(other, "暂停");
    assert.deepEqual([other.problem, other.settings.paused], ["没有暂停成功，请稍后再试", undefined]);
    other.down.clear();
    await press(other, "暂停");
    other.list[0].enable = true;
    await other.open();
    assert.deepEqual(other.settings.paused, []);
    await press(other, "暂停");
    await press(other, "退订");
    assert.deepEqual([other.list, other.settings.paused], [[], []]);
  },
  async "looking for new episodes, also when it is looking already"() {
    const world = await start({ list: [{ ...box.draft, enable: true }] });
    world.busy = 2;
    await world.tap("现在就检查新集");
    assert(world.all((p) => p.label === "现在就检查新集")[0].busy);
    await world.pass(6000);
    assert.deepEqual([world.all((p) => p.busy).length, world.problem, world.toasts], [0, null, ["暂时没有新集"]]);
    await world.tap("打开下载文件夹");
    assert.equal(world.acts[0][0], "openFolder");
  },
  async "a download that starts while it is still looking"() {
    const begin = async () => {
      const world = await start({ list: [{ ...box.draft, enable: true }] });
      world.busy = 12;
      await world.tap("现在就检查新集");
      return world;
    };
    const world = await begin(), asked = () => world.sent("torrentsInfos").length;
    await world.pass(1000);
    world.tasks = [task("青之箱 (2024)/Season 2", "[组] 青之箱 S02E09.mkv", 5)];
    await world.pass(3000);
    assert(world.section("正在下载") && world.find("现在就检查新集").busy);
    const before = asked();
    await world.pass(9000);
    assert.equal(asked() - before, 3, "one round of questions, not two");
    world.tasks = [];
    await world.pass(30000);
    assert.deepEqual([world.all((p) => p.busy).length, world.toasts], [0, []], "there was a new one");

    const left = await begin();
    left.leave();
    await left.pass(5000);
    const calls = left.calls.length;
    await left.pass(MINUTE);
    assert.equal(left.calls.length, calls);
  },
  async "the user's own ani-rss"() {
    const settings = {}, list = [{ ...box.draft, enable: true, title: "青箱", season: 2, totalEpisodeNumber: 11 }];
    const world = await start({ status: { own: false }, list, settings, files: [file("青箱/Season 2/青箱 S02E01.mkv")], watched: { 548156: [3] }, tasks: [task("anime/青箱/S2", "[组] 青箱 S02E09.mkv", 10)] });
    assert(!world.section("可以看了") && !world.find("打开下载文件夹") && world.section("已订阅"));
    assert(world.has("第 9 集"));
    assert.deepEqual([settings, world.sent("setAni")], [{}, []], "his subscriptions are left alone");
  },
  async "a broken list in the user's own ani-rss is not repaired"() {
    // Adding fails and leaves half an entry behind, it was broken before that, or it is when the page opens.
    const his = { ...box.draft, id: "his", title: "他的", bgmUrl: "https://bgm.tv/subject/111", enable: true }, status = { own: false };
    for (const before of [(w) => { w.refuses = true; }, (w) => { w.list.push({}); }]) {
      const world = await subscribe(548156, box, { status, list: [his], before });
      assert(world.has("没有成功，请稍后再试"));
      assert.deepEqual([world.sent("deleteAni"), world.list], [[], [his, {}]]);
    }
    const world = await start({ status, list: [his, {}] });
    assert.equal(world.problem, "订阅列表暂时打不开，请稍后再试");
    assert.deepEqual([world.sent("deleteAni"), world.list], [[], [his, {}]]);
  },
  async "the schedule can't be read"() {
    const world = await start({ schedule: null, list: [{ ...herb.draft, enable: true }], following: [{ subject: 548156, title: "青之箱 第二季" }] });
    assert(world.has("药屋少女的呢喃 第三季") && world.has("正在播出的番暂时读不到") && !world.section("在追，还没订阅"));
    assert.equal(world.all((p) => p.type === "poster")[0].image, herb.draft.image.replace("/r/800/", "/r/400/"));
  },
  async "forty shows with endless names in a narrow window"() {
    const list = Array.from({ length: 40 }, (_, i) => ({ ...box.draft, id: `s${i}`, title: "长".repeat(600) + i, bgmUrl: `https://bgm.tv/subject/${i + 1}`, enable: true }));
    const many = Array.from({ length: 160 }, (_, i) => airing(1000 + i, `番 ${i}`));
    const world = await start({ list, schedule: many, tasks: [task("x/Season 1", "长".repeat(80), 5)], width: 300, status: { notice: "磁盘只剩 8 GB，快放不下了。" } });
    await world.tap("其他正在播出的番");
    assert(world.has("磁盘只剩 8 GB"));
    for (const row of world.all((p) => p.type === "row" && p.children.length > 1 && clean(p.children).every((c) => c.width === 138))) assert(clean(row.children).length * 156 - 18 <= 300);
  },
};

for (const [name, check] of Object.entries(checks)) {
  try { await check(); } catch (error) {
    error.message = `${name}: ${error.message}`;
    throw error;
  }
}
console.log(`PASS 自动追番 (${Object.keys(checks).length} scenarios)`);
