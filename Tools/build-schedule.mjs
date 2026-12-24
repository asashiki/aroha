// Broadcasts of the coming days for the schedule module, from Bangumi and bangumi-data. One run a day here replaces
// hundreds of requests from every user.
//
//   node Tools/build-schedule.mjs <out.json> [<address of the published one>]
//
// A published file younger than 20 hours is kept, and so is an older one when Bangumi can't be read.
import { mkdir, rename, writeFile } from "node:fs/promises";
import { dirname } from "node:path";

const agent = "asashiki/Aroha (https://github.com/asashiki/aroha)";
const hour = 3600000, day = 24 * hour;
// Wide enough to stay useful when a few daily runs fail.
const from = Date.now() - 4 * day, to = Date.now() + 12 * day;

const wait = (ms) => new Promise((done) => setTimeout(done, ms));
/** Midnight UTC of the date in Japan, which is how Bangumi's dates parse. */
const japanDay = (at) => Math.floor((at + 9 * hour) / day) * day;
const isoDay = (on) => new Date(on).toISOString().slice(0, 10);

/** null for a 404: Bangumi hides some entries from visitors. */
async function json(url) {
  for (let attempt = 1; ; attempt++) {
    try {
      const r = await fetch(url, { headers: { "User-Agent": agent, Accept: "application/json" }, signal: AbortSignal.timeout(60000) });
      if (r.status === 404) return null;
      if (!r.ok) throw new Error(`HTTP ${r.status}`);
      return await r.json();
    } catch (e) {
      if (attempt === 3) throw new Error(`${url}: ${e.message}`);
      await wait(attempt * 2000);
    }
  }
}

const entities = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " " };
const plain = (text) => text.replace(/&(?:#(\d+)|(\w+));/g, (all, code, name) => (code ? String.fromCodePoint(code) : entities[name] ?? all)).trim();

/** Main episodes with a known date, in order. Of a long runner only the newest matter. */
async function episodes(id) {
  const page = async (offset) => (await json(`https://api.bgm.tv/v0/episodes?subject_id=${id}&type=0&limit=100&offset=${offset}`)) ?? { data: [], total: 0 };
  let { data, total } = await page(0);
  if (total > 100) ({ data } = await page(total - 100));
  return data.filter((e) => /^\d{4}-\d{2}-\d{2}$/.test(e.airdate)).map((e) => ({ number: e.ep || e.sort, on: Date.parse(e.airdate) }))
    .sort((a, b) => a.on - b.on || a.number - b.number);
}

/** Air times in the window: the first broadcast, then a rule such as `R/2026-10-05T15:00:00.000Z/P7D`. */
function times(item) {
  const begin = Date.parse(item.begin);
  const rule = /^R\/([^/]+)\/P(\d+)([DM])$/.exec(item.broadcast ?? "");
  const start = rule ? Date.parse(rule[1]) : begin, step = rule ? Number(rule[2]) : 7;
  const end = item.end ? Date.parse(item.end) + day : Infinity;
  const found = [begin];
  for (let n = 0; n === 0 || step > 0; n++) {
    const at = new Date(start);
    if (rule?.[3] === "M") at.setUTCMonth(at.getUTCMonth() + n * step);
    else at.setTime(start + n * step * day);
    if (!(at <= to && at <= end)) break;
    found.push(at.getTime());
  }
  return found.filter((at, n) => at >= from && at <= to && found.findIndex((other) => japanDay(other) === japanDay(at)) === n);
}

/** Dates by weekday, for shows nobody lists times or episode dates for. */
function weekly(weekday, start) {
  const found = [];
  for (let on = japanDay(from); on <= to; on += day) {
    if (on >= start && (new Date(on).getUTCDay() || 7) === weekday) found.push(on);
  }
  return found;
}

const numbers = (same) => (same.length ? { episode: same[0].number, ...(same.length > 1 && { last: same.at(-1).number }) } : {});

function airings({ eps, date }, weekday, items, list) {
  const timed = items.length > 0;
  // Bangumi's weekday can be that of a first broadcast decades ago, so its episode dates win over it.
  const planned = timed ? items.flatMap(times) : list.some((e) => e.on >= from) ? [] : weekly(weekday, Date.parse(date) || 0);
  const over = eps > 0 && list.length >= eps;
  const found = [], covered = new Set();
  const add = (when, near) => {
    const same = near ? list.filter((e) => e.on === near.on) : [];
    for (const e of same) covered.add(e);
    found.push({ ...when, ...numbers(same) });
  };
  for (const at of planned) {
    const on = timed ? japanDay(at) : at;
    const off = (e) => Math.abs(e.on - on);
    const near = list.filter((e) => off(e) <= 3 * day).sort((a, b) => off(a) - off(b))[0];
    // Nothing that week although later episodes have dates, or the season is over.
    if (!near && (over || list.some((e) => e.on > on))) continue;
    add(timed ? { at: new Date(at).toISOString().slice(0, 16) + "Z" } : { date: isoDay(at) }, near);
  }
  for (const e of list) if (!covered.has(e) && e.on >= from && e.on <= to) add({ date: isoDay(e.on) }, e);
  return found.sort((a, b) => ((a.at ?? a.date) < (b.at ?? b.date) ? -1 : 1));
}

const regions = { 日本: "ja", 中国: "zh", 韩国: "ko", 欧美: "en" };
const region = (subject, items) => items[0]?.lang.slice(0, 2) ?? (/[\u3040-\u30ff]/.test(subject.name) ? "ja"
  : regions[subject.meta_tags?.find((tag) => regions[tag])] ?? "");

async function build() {
  const [calendar, data] = await Promise.all([json("https://api.bgm.tv/calendar"), json("https://unpkg.com/bangumi-data@0.3/dist/data.json")]);
  const listed = new Map(calendar.flatMap((d) => d.items).filter((s) => s.type === 2).map((s) => [s.id, s.air_weekday]));
  const items = new Map();
  for (const item of data.items) {
    const begin = Date.parse(item.begin);
    if (Number.isNaN(begin)) continue;
    for (const { site, id } of item.sites) {
      if (site !== "bangumi") continue;
      items.set(Number(id), [...(items.get(Number(id)) ?? []), item]);
      // The calendar only has what is already running.
      if (begin >= from && begin <= to && ["tv", "web"].includes(item.type) && !listed.has(Number(id))) listed.set(Number(id), 0);
    }
  }
  const queue = [...listed], total = queue.length, shows = [];
  let failed = 0;
  const work = async () => {
    for (let next; (next = queue.pop()); await wait(150)) {
      const [id, weekday] = next;
      try {
        const subject = await json(`https://api.bgm.tv/v0/subjects/${id}`);
        if (!subject || subject.nsfw) continue;
        const known = items.get(id) ?? [];
        const found = airings(subject, weekday, known, await episodes(id));
        if (!found.length) continue;
        const image = subject.images?.large?.replace(/^http:/, "https:").replace("lain.bgm.tv/pic/", "lain.bgm.tv/r/400/pic/");
        const { doing = 0, wish = 0 } = subject.collection ?? {};
        shows.push({ id, title: plain(subject.name_cn || subject.name), ...(image && { image }), region: region(subject, known),
          // Before the first episode nobody is watching yet.
          watchers: found[0].episode === 1 && Date.parse(found[0].at ?? found[0].date) > Date.now() ? doing + wish : doing,
          ...(subject.eps && { eps: subject.eps }), airings: found });
      } catch (e) {
        failed++;
        console.error(`${id}: ${e.message}`);
      }
    }
  };
  await Promise.all([work(), work(), work(), work()]);
  // Half a week would look as if shows had been cancelled.
  if (total < 30 || failed > total / 10) throw new Error(`${failed} of ${total} shows could not be read`);
  shows.sort((a, b) => a.id - b.id);
  console.log(`${shows.length} of ${total} shows, ${failed} failed`);
  return { schema: 1, updated: new Date().toISOString(), source: "Bangumi, bangumi-data (CC BY 4.0)", shows };
}

const [out, published] = process.argv.slice(2);
const previous = published ? await json(published).catch(() => null) : null;
const age = previous?.schema === 1 ? Date.now() - Date.parse(previous.updated) : Infinity;
// Renamed into place, so a run that is cut off never leaves half a file to publish.
async function save(content) {
  await mkdir(dirname(out), { recursive: true });
  await writeFile(`${out}.tmp`, JSON.stringify(content));
  await rename(`${out}.tmp`, out);
}
// Before building: a run that fails or runs out of time must not take the published file offline.
if (previous) await save(previous);
if (!(age < 20 * hour)) {
  try {
    await save(await build());
  } catch (e) {
    if (!(age < 8 * day)) throw e;
    console.log(`::warning::kept the schedule from ${previous.updated}: ${e.message}`);
  }
}
