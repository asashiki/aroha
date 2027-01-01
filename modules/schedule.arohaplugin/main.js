// 番剧时间表。播出时间由 aroha.win 每天汇总一次（Tools/build-schedule.mjs）。
const SOURCE = "https://aroha.win/data/schedule.json";
const WEEKDAYS = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"];
const COLUMN = 300, GUTTER = 24;
/** 日期栏、海报和间隔有多宽。 */
const DATES = 116, POSTER = 138, GAP = 18;

let loaded = null;
let mine = new Set();
let onlyMine = aroha.settings.get("onlyMine") === true;
let first = 0;
/** 手机上看的是哪天，0 是今天。 */
let picked = 0;
let timer = 0;
const expanded = new Set();

const text = (value, style, tone, more) => ({ type: "text", text: value, style, tone, ...more });
const dayKey = (d) => [d.getFullYear(), d.getMonth() + 1, d.getDate()].map((n) => String(n).padStart(2, "0")).join("-");
const clock = (d) => `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`;
const byTime = (a, b) => (a.at?.getTime() ?? 8e15) - (b.at?.getTime() ?? 8e15) || b.show.watchers - a.show.watchers;
const popular = (list, count) => [...list].sort((a, b) => b.show.watchers - a.show.watchers).slice(0, count).sort(byTime);

/** 一小时内用手上的。用户自己按了刷新就一定重取，取不到要告诉他。 */
async function load(refresh) {
  if (loaded && !refresh && Date.now() - loaded.at < 3600000) return;
  try {
    const r = await aroha.fetch(SOURCE);
    if (r.status !== 200) throw new Error(`HTTP ${r.status}`);
    loaded = { at: Date.now(), shows: JSON.parse(r.text).shows };
  } catch (e) {
    aroha.log("取不到时间表", e);
    if (!loaded || refresh) throw new Error("时间表暂时打不开，请稍后再试");
  }
}

/** 前天到六天后，每天按时间排好。 */
function calendar() {
  const foreign = aroha.settings.get("foreign") === true;
  const byDay = new Map();
  for (const show of loaded.shows) {
    const followed = mine.has(show.id);
    if (!followed && (onlyMine || (show.region !== "ja" && !foreign))) continue;
    for (const { at: iso, date, episode, last = episode } of show.airings) {
      const at = iso ? new Date(iso) : null;
      const key = at ? dayKey(at) : date;
      if (!byDay.has(key)) byDay.set(key, []);
      byDay.get(key).push({ show, at, followed, episode, last });
    }
  }
  const now = new Date();
  return Array.from({ length: 9 }, (_, i) => {
    const date = new Date(now.getFullYear(), now.getMonth(), now.getDate() + i - 2);
    return { date, offset: i - 2, list: (byDay.get(dayKey(date)) ?? []).sort(byTime) };
  });
}

const open = ({ show }) => aroha.open({ subject: show.id, url: `https://bgm.tv/subject/${show.id}` });

function tag({ show, episode, last }) {
  if (episode === 1) return "首播";
  return last && last === show.eps ? "完结" : "";
}

function number(e) {
  if (!e.episode || e.episode === 1) return tag(e);
  const range = e.last > e.episode ? `第 ${e.episode}–${e.last} 集` : `第 ${e.episode} 集`;
  return [range, tag(e)].filter(Boolean).join(" · ");
}

function soon(at) {
  const minutes = Math.ceil((at - Date.now()) / 60000);
  return minutes < 60 ? `${minutes} 分钟后` : `${Math.round(minutes / 60)} 小时后`;
}

const card = (e, next, width) => ({
  type: "column", gap: 9, width, label: e.show.title, onTap: () => open(e), children: [
    { type: "poster", image: e.show.image, width, badge: e === next ? soon(e.at) : null },
    { type: "column", gap: 3, children: [
      { type: "row", gap: 6, align: "baseline", children: [
        text(e.at ? clock(e.at) : "时间未定", "label", "primary", { bold: true }), text(number(e), "small", "tertiary", { lines: 1 })] },
      text(e.show.title, "label", "secondary", { lines: 1 })] }],
});

const line = (e) => ({
  type: "row", gap: 11, label: e.show.title, dim: e.at !== null && e.at < Date.now(), onTap: () => open(e), children: [
    { type: "poster", image: e.show.image, width: 32 },
    { type: "column", gap: 3, grow: true, children: [
      text(e.show.title, "label", "secondary", { lines: 1 }),
      text([e.at ? clock(e.at) : "时间未定", tag(e)].filter(Boolean).join("  "), "small", "tertiary")] }],
});

function chunks(list, size) {
  return Array.from({ length: Math.ceil(list.length / size) }, (_, i) => list.slice(i * size, (i + 1) * size));
}

function band(page, { date, offset, list }, following) {
  const space = page.width - DATES;
  const perRow = Math.max(1, Math.floor((space + GAP) / (POSTER + GAP)));
  // 没有在追的动画时，热门的当大图：一行放得下就全放，否则留一栏小图。
  const fit = Math.max(1, Math.min(5, Math.floor((space - COLUMN - 36 + GAP) / (POSTER + GAP))));
  const big = following ? list.filter((e) => e.followed) : list.length <= perRow ? list : popular(list, fit);
  const small = list.filter((e) => !big.includes(e));
  const next = offset === 0 ? big.find((e) => e.at && e.at > Date.now()) : null;

  // 窄窗口里栏窄一点，小图也能排两栏。
  const column = Math.min(COLUMN, Math.max(240, Math.floor((space - GUTTER) / 2)));
  const left = space - (big.length ? big.length * (POSTER + GAP) - GAP + 36 : 0);
  const beside = big.length > 0 && left >= column;
  const columns = Math.max(1, Math.floor(((beside ? left : space) + GUTTER) / (column + GUTTER)));
  const limit = columns * (big.length && !beside ? 2 : 4);

  const key = dayKey(date), all = expanded.has(key);
  const cells = (small.length <= limit || all ? small : popular(small, limit - 1)).map(line);
  if (small.length > limit) {
    cells.push({ type: "button", style: "more", title: all ? "收起" : `还有 ${small.length - limit + 1} 部`, symbol: all ? "chevron.up" : null, onTap: () => {
      if (!expanded.delete(key)) expanded.add(key);
      page.redraw();
    } });
  }
  // 栏宽固定，靠右排，空的也占位；没有海报时第一栏占满剩下的宽度。这样每天的栏上下对得齐。
  // 旁边有海报时先往下排，和海报一样高；没有海报时各栏一样长。
  const lists = chunks(cells, Math.max(beside ? 4 : 1, Math.ceil(cells.length / columns)));
  const rest = cells.length > 0 && {
    type: "row", gap: GUTTER, align: "top", grow: !beside,
    children: Array.from({ length: columns }, (_, i) =>
      ({ type: "column", gap: 14, ...(beside || i > 0 ? { width: column } : { grow: true }), children: lists[i] ?? [] })),
  };
  const posters = big.length > 0 && {
    type: "column", gap: 22, children: chunks(big, perRow).map((row) => ({ type: "row", gap: GAP, align: "top", children: row.map((e) => card(e, next, POSTER)) })),
  };
  return {
    type: "row", id: `d${offset}`, gap: 0, align: list.length ? "top" : "center", children: [
      { type: "column", gap: 3, width: DATES, children: [
        text(String(date.getDate()), "number", "primary"),
        text(offset === 0 ? "今天" : offset === 1 ? "明天" : offset === -1 ? "昨天" : WEEKDAYS[date.getDay()], "label", "tertiary")] },
      ...(beside || !posters || !rest ? [posters, posters && { type: "spacer" }, rest || (!posters && text("没有播出", "label", "tertiary"))]
        : [{ type: "column", gap: 22, grow: true, children: [posters, rest] }])],
  };
}

/** 手机上点一天看一天，一行一部，全部列出来。日期和切换留在上面，不跟着滚走。 */
function phone(page, days, filter) {
  const { offset, list } = days.find((d) => d.offset === picked);
  const next = offset === 0 ? list.find((e) => e.at && e.at > Date.now()) : null;
  const week = { type: "week", days: days.slice(0, 7).map((d) => ({
    weekday: d.offset === 0 ? "今天" : WEEKDAYS[d.date.getDay()], day: d.date.getDate(), dots: d.list.filter((e) => e.followed).length,
    past: d.offset < 0, selected: d.offset === picked, onTap: () => {
      picked = d.offset;
      page.redraw();
      page.scrollTo("day");
    } })) };
  const row = (e) => ({
    type: "row", gap: 12, label: e.show.title, dim: offset === 0 && e.at !== null && e.at < Date.now(), onTap: () => open(e), children: [
      { ...text(e.at ? clock(e.at) : "未定", "body", "primary", { bold: true }), width: 44 },
      { type: "poster", image: e.show.image, width: 42 },
      { type: "column", gap: 4, grow: true, children: [
        text(e.show.title, "body", "primary", { bold: true, lines: 1 }),
        text([number(e), e === next && soon(e.at)].filter(Boolean).join(" · "), "small", "tertiary", { lines: 1 })] },
      e.followed && !onlyMine && text("在追", "tag")],
  });
  return [
    { type: "column", gap: 14, pinned: true, children: [week, filter] },
    list.length
      ? { type: "column", id: "day", gap: 14, children: list.map(row) }
      : { type: "empty", id: "day", symbol: "calendar", title: onlyMine ? "这天没有在追的动画播出" : "这天没有动画播出" },
    source,
  ];
}

const source = text("电视台播出时间，字幕通常更晚 · 数据来自 Bangumi 和 bangumi-data", "small", "tertiary");

function view(page) {
  const days = calendar();
  const filter = mine.size > 0 && { type: "picker", selected: onlyMine ? "mine" : "all", options: [{ value: "all", label: "全部" }, { value: "mine", label: "在追" }],
    onChange: (value) => {
      onlyMine = value === "mine";
      aroha.settings.set("onlyMine", onlyMine);
      page.redraw();
    } };
  if (page.width < 480) return phone(page, days, filter);

  const following = days.some((d) => d.list.some((e) => e.followed));
  const strip = page.width >= 700 ? days : days.slice(2);
  // 没有节目的日子不占地方，今天除外。
  const shown = days.filter((d) => d.offset >= first && (d.list.length || d.offset === 0));
  const pick = (offset) => () => {
    first = Math.min(offset, 0);
    page.redraw();
    page.scrollTo(`d${offset}`);
  };
  const week = { type: "week", days: strip.map(({ date, offset, list }) => ({
    weekday: WEEKDAYS[date.getDay()], day: date.getDate(), dots: list.filter((e) => e.followed).length,
    today: offset === 0, past: offset < 0, onTap: list.length ? pick(offset) : null })) };
  return [
    { type: "row", children: [week, { type: "spacer" }, filter] },
    onlyMine && !following
      ? { type: "empty", symbol: "calendar", title: "这几天没有在追的动画播出" }
      : shown.map((day, i) => [i > 0 && { type: "divider" }, band(page, day, following)]),
    source,
  ];
}

/** 让「35 分钟后」跟着走。 */
function tick(page) {
  clearTimeout(timer);
  timer = setTimeout(() => {
    if (!page.isOpen) return;
    page.redraw();
    tick(page);
  }, 60000);
}

aroha.pages.add({ id: "week", title: "时间表", symbol: "calendar" }, async (page, { refresh }) => {
  const [followed] = await Promise.all([aroha.library.following(), load(refresh)]);
  mine = new Set(followed.map((work) => work.subject));
  page.show(() => view(page));
  tick(page);
});
