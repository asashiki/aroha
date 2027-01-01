// 动画评分排行。各网站的评分由 aroha.win 每天汇总一次（Tools/build-ratings.mjs），这里只负责展示。
const SITE = "https://aroha.win/data/ratings/";
const HOUR = 3600000, DAY = 24 * HOUR;
const STEP = 40, LENGTH = 80, FEW = 12;
const SEASONS = ["冬季", "春季", "夏季", "秋季"];
// 换算以后的分数几乎都落在这一段。
const LOW = 5, HIGH = 10;

const pick = (key, values) => values.find((v) => v === aroha.settings.get(key)) ?? values[0];
let mode = pick("mode", ["season", "year", "top"]);
let sort = aroha.settings.get("sort") ?? "total";
/** 正在看的季度和年份，空的就是最近的。 */
let season = "", year = "";
let shown = STEP;
let index = null, failed = false, turn = 0;
const files = new Map();

const text = (value, style, tone, more) => ({ type: "text", text: value, style, tone, ...more });

// —— 数据 ——

/** 先用存着的。过了时间再取新的，取不到就继续用旧的。 */
async function read(name, age, refresh) {
  const kept = files.get(name) ?? await aroha.cache.get(name).catch(() => undefined);
  if (kept) files.set(name, kept);
  if (kept && !refresh && Date.now() - kept.at < age) return kept.data;
  try {
    const r = await aroha.fetch(`${SITE}${name}.json`);
    if (r.status !== 200) throw new Error(`HTTP ${r.status}`);
    const data = JSON.parse(r.text);
    if (data.schema !== 1) throw new Error("schema");
    files.set(name, { at: Date.now(), data });
    await aroha.cache.set(name, files.get(name)).catch((e) => aroha.log("存不下评分", e));
    return data;
  } catch (e) {
    aroha.log("取不到评分", name, e);
    failed = true;
    return kept?.data;
  }
}

const seasons = () => Object.keys(index.lists).filter((k) => k !== "top").sort(byTime);
const byTime = (a, b) => { const [y, s] = a.split("-"), [z, t] = b.split("-"); return y - z || s - t; };
const years = () => index.files.filter((f) => f !== "top").sort();

/** 有得选的时间，和现在选中的那个。新一季刚开始，有评分的还没几部时，先看上一季。 */
function period() {
  if (mode === "top") return { all: ["top"], at: "top", file: "top", title: "" };
  if (mode === "year") {
    const all = years(), full = all.filter((y) => seasons().some((s) => s.startsWith(y) && index.lists[s] >= FEW));
    const at = all.includes(year) ? year : full.at(-1) ?? all.at(-1);
    return { all, at, file: at, title: `${at} 年` };
  }
  const all = seasons(), at = all.includes(season) ? season : all.filter((s) => index.lists[s] >= FEW).at(-1) ?? all.at(-1);
  const [y, n] = at.split("-");
  return { all, at, file: y, title: `${y} 年${SEASONS[n - 1]}` };
}

function works({ at, file }) {
  const lists = files.get(file)?.data.lists;
  if (!lists) return null;
  const found = mode === "year" ? Object.values(lists).flatMap((l) => l.works) : lists[at]?.works ?? [];
  return [...new Map(found.map((w) => [w.id, w])).values()];
}

/** 换算后的分数和差距由汇总那边算好。评分人数不够的没有这一项，也就不排。 */
function ranked(list) {
  const value = sort === "total" || sort === "apart" ? (w) => w[sort] : (w) => (w.common[sort] === undefined ? undefined : w.scores[sort][0]);
  const people = (w) => (sort === "total" || sort === "apart" ? 0 : w.scores[sort][1]);
  return list.filter((w) => value(w) !== undefined).sort((a, b) => value(b) - value(a) || people(b) - people(a) || a.id - b.id);
}

// —— 页面 ——

const open = (w) => aroha.open({ subject: w.id, url: `https://bgm.tv/subject/${w.id}` });
const count = (n) => (n >= 10000 ? `${(n / 10000).toFixed(n >= 100000 ? 0 : 1)} 万` : String(n));
const own = ({ max }, [value]) => (max === 10 ? value.toFixed(1) : String(value));

/** `year` 是这张榜单的年份。作品不是那一年的（元旦前一天开播），就把年份写出来。手机上三部并排，一行写不下，日期另起一行。 */
function facts(w, year, narrow) {
  const [y, m, d] = w.date.split("-").map(Number);
  const when = mode === "top" ? String(y) : `${y === Number(year) ? "" : `${y} 年 `}${m} 月${mode === "year" ? "" : ` ${d} 日`}`;
  const eps = w.eps && `${w.eps} 集`;
  return (narrow ? [[w.type, eps], [when]] : [[w.type, when, eps]]).map((line) => text(line.filter(Boolean).join(" · "), "small", "tertiary", { lines: 1 }));
}

/** 排序用的分数，写出来就是主要的那一个。 */
const main = () => (sort === "apart" ? { key: "apart", name: "换算后差距", of: (w) => w.apart?.toFixed(1) }
  : { key: "total", name: "综合", of: (w) => w.total?.toFixed(1) });
const people = (n) => `${count(n)} 人`;

const isMain = (key) => key === sort;
/** 有分数，但评分人数太少，没有计入综合和差距。 */
const isThin = (w, key) => w.scores[key] !== undefined && w.common[key] === undefined;
const THIN = "评分人数太少，未计入";
const tone = (key) => (isMain(key) ? "primary" : "secondary");
const note = (w, key) => (isThin(w, key) ? { label: THIN, dim: true } : {});

const spoken = (w, place) => [`第 ${place} 名`, w.title, main().of(w) && `${main().name} ${main().of(w)}`,
  ...index.sources.filter((s) => w.scores[s.id]).map((s) => [`${s.name} ${own(s, w.scores[s.id])}`, people(w.scores[s.id][1]), isThin(w, s.id) && THIN].filter(Boolean).join("，"))].filter(Boolean).join("，");

/** 只在看分歧时画：换算到同一把尺子以后，几家各在哪里。 */
function scale(w, more) {
  const list = index.sources.filter((s) => w.common[s.id] !== undefined);
  return { type: "scale", min: LOW, max: HIGH, values: list.map((s) => w.common[s.id]), labels: list.map((s) => s.name),
    hints: list.map((s) => `${s.name} ${own(s, w.scores[s.id])}`), ...more };
}

function leader(w, place, width, beside, year) {
  const first = main();
  const narrow = width < 150;
  const lines = [[first.key, first.name, first.of(w), null], ...index.sources.map((s) => [s.id, s.name, w.scores[s.id] && own(s, w.scores[s.id]), w.scores[s.id]?.[1]])]
    .filter(([, , value]) => value).map(([key, name, value, votes]) => {
      const names = [text(name, "small", isMain(key) ? "primary" : "tertiary", { bold: isMain(key), lines: 1 }), votes && text(people(votes), "small", "tertiary", { lines: 1 })];
      // 手机上一行放不下网站、人数和分数，人数写在网站下面。
      return { type: "row", gap: 6, align: narrow ? "center" : "baseline", children: [
        narrow ? { type: "column", gap: 1, children: names } : names, { type: "spacer" }, text(value, "heading", tone(key), note(w, key))] };
    });
  const words = { type: "column", gap: 10, ...(beside ? { grow: true } : { width }), children: [
    { type: "column", gap: 3, children: [
      text(String(place), "number", "primary"),
      text(w.title, "heading", "primary", { lines: 2 }),
      facts(w, year, narrow)] },
    sort === "apart" && scale(w), { type: "column", gap: narrow ? 8 : 5, children: lines }] };
  return { type: beside ? "row" : "column", gap: beside ? 18 : 10, align: beside ? "top" : "start", width, label: spoken(w, place), onTap: () => open(w), children: [
    { type: "poster", image: w.image, width: beside ? Math.min(180, Math.floor(width * 0.44)) : width }, words] };
}

function table(list, from, width, year) {
  const wide = width >= 640, phone = width < 480, first = main(), sites = index.sources.filter((s) => list.some((w) => w.scores[s.id]));
  const columns = [[first.key, first.name], ...sites.map((s) => [s.id, s.name])];
  // 宽的时候数字列跟着变宽，不然片名和分数隔得太远。
  const column = width >= 1100 ? Math.floor((width * 0.47) / columns.length) - 12 : phone ? 36 : 72;
  const strip = sort === "apart" && width >= 880 ? Math.min(360, Math.floor((width - 120 - (column + 12) * columns.length) * 0.5)) : 0;
  // 数字靠右，最后一列正好和页面右边对齐。
  const right = (children) => ({ type: "column", gap: 0, width: column, align: "end", children });
  const head = wide && { type: "row", gap: 12, children: [{ type: "spacer" },
    ...columns.map(([key, name]) => right([text(name, "small", isMain(key) ? "primary" : "tertiary", { lines: 1, bold: isMain(key) })]))] };
  const cell = (w, key) => {
    const site = index.sources.find((s) => s.id === key), score = site ? w.scores[key] : first.of(w);
    if (score === undefined) return right([text("–", "title", "tertiary")]);
    return right([text(site ? own(site, score) : score, "title", tone(key), note(w, key)), site && !phone && text(people(score[1]), "small", "tertiary", { lines: 1 })]);
  };
  // 窄窗口里各家排成一行小字，分数和人数都在。
  const small = (w) => ({ type: "row", gap: phone ? 8 : 14, children: index.sources.filter((s) => w.scores[s.id]).map((s) => ({ type: "column", gap: 1, children: [
    text(`${s.name} ${own(s, w.scores[s.id])}`, "small", tone(s.id), { bold: isMain(s.id), lines: 1, ...note(w, s.id) }),
    text(people(w.scores[s.id][1]), "small", "tertiary", { lines: 1 })] })) });
  const row = (w, i) => ({ type: "row", gap: phone ? 10 : 12, label: spoken(w, from + i), onTap: () => open(w), children: [
    text(String(from + i), "heading", "tertiary", { width: phone ? 22 : 32 }),
    { type: "poster", image: w.image, width: wide ? 44 : phone ? 48 : 56 },
    { type: "column", gap: wide ? 4 : 5, grow: true, children: [
      text(w.title, "body", "primary", { bold: true, lines: 2 }), facts(w, year), !wide && small(w)] },
    strip > 0 && scale(w, { width: strip }),
    wide ? columns.map(([key]) => cell(w, key)) : cell(w, sites.some((s) => s.id === sort) ? sort : first.key)] });
  return [head, { type: "column", gap: 18, children: list.map(row) }];
}

function board(page, now) {
  const all = works(now), list = ranked(all), width = page.width;
  if (!list.length) return { type: "empty", symbol: "chart.bar.xaxis", title: index.sources.some((s) => s.id === sort) && all.some((w) => w.total !== undefined)
    ? `${index.sources.find((s) => s.id === sort).name} 还没有足够的评分` : "还没有足够的评分" };
  const beside = width >= 900, space = beside ? 36 : width < 480 ? 14 : 20, column = Math.floor((width - 2 * space) / 3);
  const visible = list.slice(0, Math.min(shown, LENGTH)), rest = Math.min(list.length, LENGTH) - visible.length;
  const missing = all.length - list.length;
  return [
    { type: "row", gap: space, align: "top", children: visible.slice(0, 3).map((w, i) => leader(w, i + 1, column, beside, now.file)) },
    visible.length > 3 && { type: "divider" },
    visible.length > 3 && table(visible.slice(3), 4, width, now.file),
    rest > 0 && { type: "button", style: "more", symbol: "chevron.down", title: `还有 ${rest} 部`, onTap: () => { shown += STEP; page.redraw(); } },
    missing > 0 && rest === 0 && list.length <= LENGTH && text(`另有 ${missing} 部评分还不够`, "small", "tertiary"),
  ];
}

function view(page) {
  const now = period(), at = now.all.indexOf(now.at), day = new Date(index.updated);
  const go = (steps) => () => {
    if (mode === "year") year = now.all[at + steps]; else season = now.all[at + steps];
    shown = STEP;
    return refresh(page);
  };
  const choose = (key, set) => (value) => {
    set(value);
    aroha.settings.set(key, value);
    shown = STEP;
    return refresh(page);
  };
  if (!["total", "apart", ...index.sources.map((s) => s.id)].includes(sort)) sort = "total";
  const times = { type: "picker", selected: mode, options: [["season", "季度"], ["year", "年度"], ["top", "历史"]].map(([value, label]) => ({ value, label })),
    onChange: choose("mode", (value) => { mode = value; }) };
  const orders = { type: "picker", selected: sort, options: [{ value: "total", label: "综合" }, ...index.sources.map((s) => ({ value: s.id, label: s.name })), { value: "apart", label: "分歧" }],
    onChange: choose("sort", (value) => { sort = value; }) };
  const steps = now.title && [
    { type: "button", style: "plain", symbol: "chevron.left", label: "往前", disabled: at <= 0, onTap: go(-1) },
    text(now.title, "label", "primary", { bold: true }),
    { type: "button", style: "plain", symbol: "chevron.right", label: "往后", disabled: at >= now.all.length - 1, onTap: go(1) }];
  const ready = works(now);
  return [
    page.width >= 760 ? { type: "row", gap: 14, children: [times, steps, { type: "spacer" }, orders] }
      : { type: "column", gap: 12, children: [{ type: "row", gap: 14, children: [times, { type: "spacer" }, steps && { type: "row", gap: 6, children: steps }] }, orders] },
    ready ? board(page, now) : failed ? retry(page) : { type: "button", style: "plain", title: "正在读取", busy: true },
    { type: "row", gap: 14, children: [
      text(`${failed ? "暂时连不上 aroha.win，" : ""}更新于 ${day.getMonth() + 1} 月 ${day.getDate()} 日`, "small", "tertiary", { grow: true }),
      index.sources.map(({ name, url }) => ({ type: "button", style: "more", symbol: "arrow.up.right", title: name, label: `打开 ${name}`, onTap: () => aroha.open({ url }) }))] },
  ];
}

const retry = (page) => ({ type: "empty", symbol: "wifi.slash", title: "暂时连不上 aroha.win", children: [
  { type: "button", title: "重试", onTap: () => refresh(page, { refresh: true }) }] });

/** 先画手上有的，再补新的。中途又点了别处，这一次就作废。 */
async function refresh(page, options) {
  const mine = ++turn, again = options?.refresh === true;
  failed = false;
  const show = () => { if (mine === turn) page.show(() => (index ? view(page) : retry(page))); };
  index ??= (await aroha.cache.get("index").catch(() => undefined))?.data ?? null;
  if (index) {
    const { file } = period();
    if (!files.has(file)) {
      const kept = await aroha.cache.get(file).catch(() => undefined);
      if (kept) files.set(file, kept);
    }
    show();
  }
  const fresh = await read("index", 6 * HOUR, again);
  if (mine !== turn) return;
  if (fresh) {
    index = fresh;
    const { file } = period();
    // 往年的很少变。
    await read(file, file === "top" || Number(file) < new Date().getFullYear() - 1 ? 7 * DAY : 6 * HOUR, again);
  }
  show();
}

aroha.pages.add({ id: "ranking", title: "评分排行", symbol: "chart.bar.xaxis" }, refresh);
