// 观看统计。记录由 Aroha 保存，这里只负责展示。
const WEEKDAYS = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"];

let unit = ["week", "month", "year", "all"].find((u) => u === aroha.settings.get("unit")) ?? "month";
let back = 0;

const text = (value, style, tone, more) => ({ type: "text", text: value, style, tone, ...more });
const dayKey = (d) => [d.getFullYear(), d.getMonth() + 1, d.getDate()].map((n) => String(n).padStart(2, "0")).join("-");
const parse = (key) => { const [y, m, d] = key.split("-").map(Number); return new Date(y, m - 1, d); };
const spoken = (d) => `${d.getMonth() + 1} 月 ${d.getDate()} 日`;

function hours(minutes) {
  const all = Math.round(minutes), h = Math.floor(all / 60), m = all % 60;
  return h === 0 ? `${m} 分` : m === 0 ? `${h} 小时` : `${h} 小时 ${m} 分`;
}

/** 当前要看的时间段。`first` 是最早一条记录的日期。 */
function period(first) {
  const now = new Date(), y = now.getFullYear(), m = now.getMonth(), d = now.getDate();
  if (unit === "week") {
    const from = new Date(y, m, d - (now.getDay() + 6) % 7 - 7 * back);
    const to = new Date(from.getFullYear(), from.getMonth(), from.getDate() + 6);
    const end = to.getMonth() === from.getMonth() ? `${to.getDate()} 日` : spoken(to);
    return { from, to, title: `${spoken(from)} – ${end}`, step: "day", label: (_, i) => WEEKDAYS[i] };
  }
  if (unit === "month") {
    const from = new Date(y, m - back, 1), to = new Date(y, m - back + 1, 0);
    return { from, to, title: `${from.getFullYear()} 年 ${from.getMonth() + 1} 月`, step: "day", label: (date) => sparse(date.getDate()) };
  }
  if (unit === "year") {
    return { from: new Date(y - back, 0, 1), to: new Date(y - back, 11, 31), title: `${y - back} 年`, step: "month", label: (date) => `${date.getMonth() + 1} 月` };
  }
  const from = first ? parse(first) : new Date(y, m, d), months = (y - from.getFullYear()) * 12 + m - from.getMonth() + 1;
  const base = { from, to: new Date(y, m, d), title: from.getFullYear() === y ? `${spoken(from)}至今` : `${from.getFullYear()} 年 ${from.getMonth() + 1} 月至今` };
  if ((now - from) / 86400000 < 31) return { ...base, step: "day", label: (date, i) => (i === 0 ? String(date.getDate()) : sparse(date.getDate())) };
  if (months <= 24) return { ...base, step: "month", label: (date) => `${date.getMonth() + 1} 月` };
  return { ...base, step: "year", label: (date) => String(date.getFullYear()) };
}

const sparse = (day) => (day === 1 || day % 5 === 0 ? String(day) : "");

/** 每根柱子的分钟数，还没到的是 null。 */
function bars({ from, to, step, label }, byDay) {
  const size = { day: 10, month: 7, year: 4 }[step];
  const totals = {};
  for (const [key, minutes] of Object.entries(byDay)) totals[key.slice(0, size)] = (totals[key.slice(0, size)] ?? 0) + minutes;
  const values = [], labels = [], now = new Date();
  let date = step === "day" ? from : new Date(from.getFullYear(), step === "month" ? from.getMonth() : 0, 1);
  for (let i = 0; date <= to; i++) {
    values.push(date > now ? null : totals[dayKey(date).slice(0, size)] ?? 0);
    labels.push(label(date, i));
    date = new Date(date.getFullYear() + (step === "year"), date.getMonth() + (step === "month"), date.getDate() + (step === "day"));
  }
  return { values, labels };
}

/** 最常看的那一段：从最高的一小时往两边伸，低于六成就停。 */
function peak(byHour) {
  const top = Math.max(...byHour);
  if (!top) return "";
  let from = byHour.indexOf(top), length = 1;
  while (length < 24 && byHour[(from + 23) % 24] >= top * 0.6) { from = (from + 23) % 24; length++; }
  while (length < 24 && byHour[(from + length) % 24] >= top * 0.6) length++;
  return length === 24 ? "全天" : `${from} – ${(from + length) % 24} 点`;
}

const ranked = (work, top) => ({
  type: "row", gap: 16, children: [
    { type: "poster", image: { work: work.work }, width: 44 },
    { type: "column", gap: 8, grow: true, children: [
      { type: "row", gap: 16, align: "baseline", children: [
        text(work.title, "body", "primary", { bold: true, lines: 1, grow: true }), text(hours(work.minutes), "label", "secondary", { lines: 1 })] },
      { type: "progress", value: work.minutes / top },
      work.episodes > 0 && text(`${work.episodes} 集`, "small", "tertiary")] }],
});

/** 分享图里一段文字最多 100 字，下载来的文件名可能更长。 */
const short = (title) => [...title].slice(0, 100).join("");

function share(range, data, chart) {
  const [lead, ...others] = data.works;
  aroha.share({
    title: range.title, minutes: data.minutes, bars: chart,
    image: lead && { work: lead.work }, lead: lead && { title: short(lead.title), minutes: lead.minutes },
    facts: [[data.works.length, "部作品"], [data.episodes, "集"], [data.days, "天"], [peak(data.byHour), "最常看"]]
      .filter(([value]) => value).map(([value, label]) => ({ value: String(value), label })),
    items: others.slice(0, 6).map((w) => ({ image: { work: w.work }, title: short(w.title), minutes: w.minutes })),
  });
}

/** 手机上一根柱子下面放不下「12 月」。 */
const brief = (labels) => labels.map((label, i) => (labels.length > 12 && label.endsWith("月") && i % 3 ? "" : label.replace(" 月", "")));

function view(page, range, data) {
  const chart = bars(range, data.byDay);
  const go = (steps) => () => { back += steps; return refresh(page); };
  const empty = !data.minutes, phone = page.width < 480;
  const units = { type: "picker", selected: unit, options: [["week", "周"], ["month", "月"], ["year", "年"], ["all", "全部"]].map(([value, label]) => ({ value, label })),
    onChange: (value) => {
      unit = value;
      back = 0;
      aroha.settings.set("unit", unit);
      return refresh(page);
    } };
  const steps = [
    unit !== "all" && { type: "button", style: "plain", symbol: "chevron.left", label: "往前", disabled: !data.first || parse(data.first) >= range.from, onTap: go(1) },
    text(range.title, "label", "primary", { bold: true }),
    unit !== "all" && { type: "button", style: "plain", symbol: "chevron.right", label: "往后", disabled: back === 0, onTap: go(-1) }];
  const sharing = { type: "button", style: "plain", symbol: "square.and.arrow.up", label: "分享", disabled: empty, onTap: () => share(range, data, chart) };
  const header = phone ? { type: "column", gap: unit === "all" ? 16 : 10, children: [{ type: "row", children: [units, { type: "spacer" }, sharing] }, { type: "row", gap: 10, children: steps }] }
    : { type: "row", gap: 14, children: [units, { type: "spacer" }, steps, sharing] };
  if (empty) {
    return [header, { type: "empty", symbol: "chart.bar", title: data.first ? "这段时间没有观看记录" : "还没有观看记录", text: data.first ? null : "看过的片子会出现在这里" }];
  }

  const watched = `${data.days} 天里看了 ${data.works.length} 部作品` + (data.episodes ? `，共 ${data.episodes} 集` : "");
  const top = { type: "column", gap: 20, grow: true, children: [
    text("看得最多", "heading"), { type: "column", gap: 18, children: data.works.slice(0, 5).map((w) => ranked(w, data.works[0].minutes)) }] };
  const clock = { type: "clock", hours: data.byHour, text: peak(data.byHour), caption: "最常看" };
  const when = { type: "column", gap: 20, grow: phone, children: [
    text("常看时段", "heading"), phone ? { type: "row", gap: 0, children: [{ type: "spacer" }, clock, { type: "spacer" }] } : clock] };
  const started = data.first && parse(data.first);
  return [header, { type: "column", gap: 32, children: [
    { type: "column", gap: 4, children: [{ type: "duration", minutes: data.minutes }, text(watched, "body", "secondary")] },
    { type: "bars", ...chart, labels: phone ? brief(chart.labels) : chart.labels },
    { type: page.width >= 760 ? "row" : "column", gap: page.width >= 760 ? 72 : 36, align: page.width >= 760 ? "top" : "start", children: [top, when] },
    started > range.from && started <= range.to && unit !== "all" && text(`从 ${spoken(started)}开始记录`, "small", "tertiary")] }];
}

async function refresh(page) {
  const asked = [unit, back].join();
  let range = period(null);
  const data = await aroha.history.summary(unit === "all" ? {} : { from: dayKey(range.from), to: dayKey(range.to) });
  if (asked !== [unit, back].join()) return;
  if (unit === "all") range = period(data.first);
  page.show(() => view(page, range, data));
}

aroha.pages.add({ id: "stats", title: "观看统计", symbol: "chart.bar" }, refresh);
