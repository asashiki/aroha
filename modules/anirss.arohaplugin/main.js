// 自动追番：安装、启停和播放由 Aroha 负责，这里是选字幕组的规则、数据和页面。
// 集号只有一种：Bangumi 这个条目里的第几集（ep）。文件名里的 SxxEyy、notDownload 和 library.watched 都是它。
const SCHEDULE = "https://aroha.win/data/schedule.json";
const CHAPTERS = "https://api.bgm.tv/v0/episodes";
const MINUTE = 60000, DAY = 1440 * MINUTE;

const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
const subjectOf = (sub) => Number(/subject\/(\d+)/.exec(sub.bgmUrl)?.[1]) || 0;
const folderOf = (title, season) => `${title}/Season ${season}`.normalize("NFC");
const withoutYear = (title) => title.replace(/ ?\((19|20)\d{2}\)$/, "");
const withoutSeason = (title) => title.replace(/ ?(第 ?[一二三四五六七八九十\d]+ ?[季期]|Season ?\d+|\d+(st|nd|rd|th) Season)$/i, "") || title;

/** 能直接给用户看的原因。其他错误只进日志。 */
class Reason extends Error {}

// ———— 规则：选哪个字幕组 ————

const SOURCES = [{ id: "anibt", type: "ani-bt" }, { id: "ag", type: "anime-garden" }, { id: "mikan", type: "mikan" }];
/** 超过这么多集的番不补前面的。 */
const LONG = 100;

// 这几条会原样交给 ani-rss，要同时是合法的 Java 正则。
const SIMPLIFIED = "简|簡|[Cc][Hh][Ss]|(?<![A-Za-z])GB(?![A-Za-z])";
const HD = "1080";
// ani-rss 默认的 \d-\d 会挡掉「Ranma 1-2」，这里只挡真的范围：01-12、01～12。
const PACK = "\\d-E?\\d{2}(?!\\d|[Bb]it)|\\d ?[~～] ?\\d|合集";
const EXCLUDE = ["[47][28]0[Pp]", PACK, "特别篇"];
const patterns = new Map([SIMPLIFIED, HD, ...EXCLUDE].map((rule) => [rule, new RegExp(rule)]));
const matches = (rule, title) => patterns.get(rule).test(title);
const CHINESE = /繁|[Cc][Hh][Tt]|BIG5|中文|中字|[双雙][语語]/;
// 照抄 ani-rss 4.1.3 的 RenameUtil.REG_STR，才能和它读出同样的集号。
const NUMBER = /(.*|\[.*])(( - |Vol |[Ee][Pp]?)\d+(\.5)?( ?\(\d+\))?|【\d+(\.5)?】|\[\d+(\.5)?( ?\(\d+\))?( ?[vV]\d)?( ?END)?( ?完)?( ?FIN)?]|第\d+(\.5)?[话話集]( - END)?|^\[TOC].* \d+|^六四位元字幕组.*★\d+(\.5)?★)/;

function numberIn(title) {
  const found = /\d+(\.5)?/.exec(NUMBER.exec(title.trim().replace(/\[[A-Z\d]{8}]$/, "").trim())?.[2] ?? "");
  return found && !found[1] ? Number(found[0]) : null;
}

const time = (text) => new Date((text ?? "").replace(" ", "T")).getTime() || Date.now();

const HASH = "\\[[A-Z\\d]{8}]\\s*$"; // 标题末尾的校验码，ani-rss 读集号前会去掉
/** NUMBER 里集号的几种写法，`n` 是对数字的要求。 */
const token = (n) => `(?:(?: - |Vol |[Ee][Pp]?)${n}|【${n}(?:\\.5)?】|\\[${n}(?:\\.5)?(?: ?\\(\\d+\\))?(?: ?[vV]\\d)?(?: ?END)?(?: ?完)?(?: ?FIN)?]|第${n}(?:\\.5)?[话話集])`;

/** 能用来挡集号的总集数，0 是不知道。长篇每周加章节，章节和总集数对不上的还没填全，都不能信。 */
const limitOf = (total, chapters) => total <= LONG && chapters.length === total ? total : 0;

/**
 * 挡掉不属于这部番的集号：多出来的第 0 集，和超过总集数 `total` 的。也要是合法的 Java 正则。
 * ani-rss 按读到几集来数，写进 notDownload 的也算，多读到一个就会提前一集停。所以要让它读不到。
 */
function strangers(total, offset) {
  const own = total ? Array.from({ length: total }, (_, i) => i + 1 - offset).join("|") : offset > 0 ? "\\d+" : "[1-9]\\d*";
  const other = `(?!0*(?:${own})(?!\\d))\\d+`;
  // 和 ani-rss 一样只看标题里最后一个集号。
  return `^(?:(?:(?!${HASH}).)*?(?!${HASH})${token(other)}|(?:\\[TOC]|六四位元字幕组)\\D*${other})(?:(?!${HASH}|${token("\\d+")}).)*(?:${HASH}|$)`;
}

/**
 * 字幕组的集号加多少才是 Bangumi 的集号（ep），说不准就是 null。
 * 字幕组可能按 ep 数，也可能按 sort 数（接着上一季，或者从 0 开始）。每一集都要在播出之后才发布，恰好一种数法说得通才用。
 * 有的番网上比 Bangumi 写的日期早一两周播，所以从 1 数起的都说不通时，再放宽到四周，但要有证据，见 isOut。
 * 把前半季当成后半季会差得更多。
 */
function offsetFor(found, { chapters, eps }) {
  const earliest = new Map(); // 同一集发过几次的，看最早一次：只要有一次早得不对，就是混了别的编号
  for (const { number, at } of found) earliest.set(number, Math.min(at, earliest.get(number) ?? Infinity));
  const aired = new Map(chapters.map((c) => [c.ep, c.aired])), first = Math.min(...earliest.keys());
  const later = chapters.filter((c) => Math.max(c.ep, c.sort) >= first), shifts = new Set(later.map((c) => c.sort - c.ep));
  const total = Math.max(eps ?? 0, ...aired.keys()) || Infinity, hasZero = chapters.some((c) => c.sort === 0);
  const isRight = (epOf, days) => {
    let count = 0;
    return [...earliest].every(([number, at]) => {
      const ep = epOf(number);
      // 多出来的特别篇。Bangumi 自己有第 0 集时就不是特别篇。
      if (!(ep >= 1)) return number === 0 && !hasZero;
      if (ep > total) return ep <= total + 2;
      count++;
      // 不知道播出日期时，只相信从 1 数起的。
      return aired.get(ep) ? at > aired.get(ep) - days * DAY : earliest.has(1);
    }) && count > 0;
  };
  // 两种数法只差一集时，和早一周放出分不开，光看日期不够。
  const end = limitOf(eps, chapters), hasEnd = end > 0 && earliest.has(end);
  // Bangumi 从第 0 集数起：要有第 0 集，或者有最后一集（13 集的番是 12 还是 13）才能定。
  if (hasZero && !earliest.has(0) && !hasEnd) return null;
  // Bangumi 从 1 数起，资源里却有第 0 集：可能就是第 1 集。比 01 晚、早十天以上，或者最后一集也有了，才是特别篇。
  if (!hasZero && earliest.has(0) && !hasEnd && isRight((number) => number + 1, Infinity)) {
    const gap = earliest.get(1) - earliest.get(0);
    if (!earliest.has(1) || (gap > -DAY && gap < 10 * DAY)) return null;
  }
  /**
   * 早很多天的，可能真的早播，也可能编号整体多一（一小时的首播算成 01 和 02），两种的日期一模一样。能证明是真的早播，有两种情况：
   * 一、最新一集刚发布，Bangumi 上这一集已经有不少评论，下一集还没有。编号多一的，这时评论还停在前一集。
   *    发布两天以后就不算：番真的早播、编号又多一时，慢几天的字幕组会等到下一集也有评论。前五集不算：可能提前放映过。
   * 二、整部播完，又没有多出一集。编号多一的，这时该有下一个编号了。
   */
  const isOut = (epOf) => {
    // 同一个编号隔了快一周又发一次，可能混着两种编号。
    if (found.some(({ number, at }) => at > earliest.get(number) + 5 * DAY)) return false;
    const newest = Math.max(...earliest.keys()), ep = epOf(newest), date = aired.get(ep), talk = (n) => chapters.find((c) => c.ep === n)?.talk;
    const before = chapters.filter((c) => c.ep < ep && c.ep >= ep - 5).map((c) => c.talk).sort((a, b) => a - b);
    const enough = Math.max(5, before[before.length >> 1] / 2);
    if (!before.length || !date || !(talk(ep) >= enough)) return false;
    if (Date.now() < date) return before.length === 5 && Date.now() < earliest.get(newest) + 2 * DAY && talk(ep + 1) < enough;
    // 编号多一的话，这个字幕组最慢的一次用了多久。中间停播过一周的，不算它慢。
    const slowest = Math.max(...[...earliest].map(([number, at]) => Math.min(at - (aired.get(epOf(number) - 1) ?? at), at - (aired.get(epOf(number)) ?? at) + 7 * DAY)));
    return ep === Math.max(...aired.keys()) && Date.now() > date + Math.max(2 * DAY, slowest + DAY);
  };
  const known = [...new Set([0, ...(shifts.size === 1 ? shifts : [])])];
  for (const days of earliest.has(1) ? [2, 28] : [2]) {
    // sort 中间断开（比如把第 6.5 集也算进去）时，按 sort 数的字幕组没法用一个数换算。
    if (shifts.size > 1 && isRight((number) => later.find((c) => c.sort === number)?.ep, days)) return null;
    const fits = known.filter((shift) => isRight((number) => number - shift, days));
    if (!fits.length) continue;
    const [shift] = fits, extra = end > 0 && earliest.get(end + shift + 1);
    // 最后一集播出以后还有下一个编号，也像是整体多一。更早就有的是别的东西，不管它。
    if (fits.length > 1 || (extra && !(extra < aired.get(end) - 2 * DAY)) || (days > 2 && !isOut((number) => number - shift))) return null;
    return 0 - shift;
  }
  return null;
}

/** 有哪些集、缺哪些集。`whole` 为 false：手上只是最近的一部分。 */
function measure(option, found, offset, watched, total, whole) {
  const episodes = [...new Set(found.map((f) => f.number + offset))].filter((n) => n > 0 && n <= (total || Infinity)).sort((a, b) => a - b);
  const last = episodes.at(-1), missing = [];
  for (let n = whole ? 1 : episodes[0]; last <= LONG && n < last; n++) if (!episodes.includes(n) && !watched.has(n)) missing.push(n);
  Object.assign(option, { offset, episodes, last, missing });
}

/** 一个字幕组能不能用。返回候选，或者 "pack"、"unclear"、null。 */
function assess(source, group, show) {
  const numbered = group.items.filter(({ title }) => !EXCLUDE.some((rule) => matches(rule, title)) && numberIn(title) !== null);
  if (!numbered.length) return group.items.some(({ title }) => matches(PACK, title)) ? "pack" : null;
  let items = numbered;
  const match = [];
  for (const rule of [SIMPLIFIED, HD]) {
    const left = items.filter(({ title }) => matches(rule, title));
    if (left.length) { items = left; match.push(rule); }
  }
  const found = items.map(({ title, publishedAt }) => ({ number: numberIn(title), at: time(publishedAt) }));
  const offset = offsetFor(found, show);
  if (offset === null) return "unclear";
  const language = match.includes(SIMPLIFIED) ? 0 : items.some(({ title }) => CHINESE.test(title)) ? 1 : 2;
  const option = { source, group, match, language, updated: time(group.lastUpdatedAt), checked: false };
  measure(option, found, offset, show.watched, limitOf(show.eps, show.chapters), source.id !== "mikan"); // 蜜柑只列最近 15 条
  return option.episodes.length ? option : null;
}

/** 越小越好：简体、有 1080p、不缺集、没有停更是 0。停更：比最新的落后两成以上，长篇是落后两集以上。 */
const price = (option, newest) => [0, 1, 4][option.language] + (option.match.includes(HD) ? 0 : 0.5)
  + (option.missing.length ? 2 : 0) + (newest - option.last > (newest > LONG ? 2 : Math.max(1, newest * 0.2)) ? 2 : 0);

let limitedUntil = 0; // AniBT 请求太密会拒绝约一分钟

const ask = (name, body) => aroha.service.call(name, { body, timeout: 10 });

async function groupsFrom(source, show) {
  const groups = async (id) => (await ask("rssSource/groups", { source, id: String(id) })) ?? [];
  if (source !== "mikan") return groups(show.id);
  // 蜜柑只能按名字找，打开以后再核对条目编号。
  const { weeks } = await ask("rssSource/list", { source, text: withoutSeason(show.title) });
  const pages = weeks.flatMap((week) => week.items).sort((a, b) => (b.title === show.title) - (a.title === show.title));
  for (const page of pages.slice(0, 3)) {
    const list = await groups(page.id);
    if (list.some((group) => Number(group.bgmId) === show.id)) return list;
  }
  return [];
}

/** 依次问三个来源。标题看着最好的先预览，预览和标题说的不一样就重新排。 */
async function choose(show, draft) {
  let options = [], reached = false, failed = false, pack = false, unclear = false, tries = 0;
  const failures = {};
  const trouble = (source, e) => {
    aroha.log(`${show.id} ${source}`, e);
    failed = true;
    failures[source] = (failures[source] ?? 0) + 1;
    const isLimited = source === "anibt" && /\b429\b/.test(e.message);
    if (isLimited) limitedUntil = Date.now() + MINUTE;
    // 可能只是这个字幕组的打不开，第二次还不行就不再问这个网站了。
    if (isLimited || failures[source] > 1) options = options.filter((o) => o.checked || o.source.id !== source);
  };
  const best = async (limit) => {
    while (options.length) {
      const newest = Math.max(...options.map((o) => o.last));
      options.sort((a, b) => price(a, newest) - price(b, newest) || a.missing.length - b.missing.length || b.updated - a.updated);
      const [option] = options;
      if (price(option, newest) > limit) return null;
      if (option.checked) return option;
      if (++tries > 10) { options = options.filter((o) => o.checked); continue; }
      const ani = await draft(option);
      try {
        const { items } = await aroha.service.call("previewAni", { body: subscription(ani, option), timeout: 60 });
        const found = items.map((item) => ({ number: item.episode - option.offset, at: time(item.pubDate) }));
        if (found.length && offsetFor(found, show) === option.offset) {
          measure(option, found, option.offset, show.watched, limitOf(ani.totalEpisodeNumber, show.chapters), true);
          option.checked = true;
          continue;
        }
        if (found.length) unclear = true;
      } catch (e) { trouble(option.source.id, e); }
      options = options.filter((o) => o !== option);
    }
    return null;
  };
  for (const source of SOURCES) {
    if (source.id === "anibt" && Date.now() < limitedUntil) { failed = true; continue; }
    try {
      for (const group of await groupsFrom(source.id, show)) {
        const option = assess(source, group, show);
        if (option === "pack") pack = true;
        else if (option === "unclear") unclear = true;
        else if (option) options.push(option);
      }
      reached = true;
    } catch (e) { trouble(source.id, e); }
    const found = await best(0.5);
    if (found) return found;
  }
  const found = await best(Infinity);
  if (found) return found;
  throw new Reason(isUpcoming(show) ? "还没开播，播出后再来订阅" : unclear ? "集数对不上，暂时不能自动下载"
    : pack ? "只有整季合集，暂不支持" : !reached || failed ? "暂时连不上资源网站，请稍后再试" : "暂时没有可用的资源");
}

const subscription = (ani, { source, group, match, offset }) =>
  ({ ...ani, url: group.rss, subgroup: group.name, type: source.type, match, exclude: EXCLUDE, offset });

// ———— 规则：订阅一部番 ————

/** 文件夹名。太长的话，ani-rss 会把文件名末尾的集号截掉。 */
const cleanTitle = (title, length = 50) => [...title.replaceAll("1/2", "½").replace(/\$\{|[/\\:*?"<>|\p{Cc}]/gu, " ").replace(/ {2,}/g, " ").trim().replace(/^\.+/, "")]
  .slice(0, length).join("").trim();

/** 半条订阅会让整个列表打不开，所以缺一样都不提交。 */
const isComplete = (ani) => ["id", "title", "url", "subgroup", "type", "bgmUrl", "releaseDate"].every((key) => typeof ani[key] === "string" && ani[key])
  && ["season", "offset", "totalEpisodeNumber", "currentEpisodeNumber"].every((key) => Number.isInteger(ani[key]))
  && ["enable", "ova", "omit", "downloadNew", "globalExclude", "customDownloadPath", "customEpisode", "customRenameTemplateEnable"].every((key) => typeof ani[key] === "boolean")
  && ["match", "exclude", "notDownload", "standbyRssList"].every((key) => Array.isArray(ani[key]));

/** 订阅列表。没有编号的坏记录会让它打不开，`repair` 时先删掉再读。只修 Aroha 自己的，用户自己的 ani-rss 不动。 */
async function subscriptions(repair) {
  const read = async () => (await aroha.service.call("listAni")).weekList.flatMap((week) => week.items);
  try { return await read(); } catch (e) {
    if (!repair) throw e;
    aroha.log("订阅列表打不开，删掉坏记录", e);
    await aroha.service.call("deleteAni", { body: [null] }).catch(() => {});
    return read();
  }
}

async function chaptersOf(subject) {
  const page = async (offset) => {
    const r = await aroha.fetch(`${CHAPTERS}?subject_id=${subject}&type=0&limit=200&offset=${offset}`);
    if (r.status !== 200) throw new Error(`章节 ${r.status}`);
    return JSON.parse(r.text);
  };
  try {
    const { data, total } = await page(0);
    if (total > 200) data.push(...(await page(Math.max(200, total - 200))).data);
    return data.filter((c) => c.ep > 0).map((c) => ({ ep: c.ep, sort: c.sort, aired: Date.parse(c.airdate) || null, talk: c.comment ?? 0 }));
  } catch (e) {
    aroha.log("读不到章节，只用从 1 数起的字幕组", e);
    return [];
  }
}

/** 返回要告诉用户的话，没有就是 ""。 */
async function subscribe(show) {
  const [subs, chapters, seen, files] = await Promise.all([subscriptions(service.own), chaptersOf(show.id), aroha.library.watched([show.id]),
    service.own ? aroha.service.files().then(shelve) : new Map()]);
  if (subs.some((sub) => subjectOf(sub) === show.id)) return "";
  const watched = new Set(seen[show.id]), owners = service.own ? remember(subs) : {};

  let ani = null;
  const draft = async ({ source, group }) => {
    if (ani) return ani;
    const bgmUrl = `https://bgm.tv/subject/${show.id}`;
    try {
      ani = await aroha.service.call("rssToAni", { body: { url: group.rss, type: source.type, bgmUrl, subgroup: group.name, enable: true }, timeout: 90 });
    } catch (e) {
      aroha.log(`${show.id} 资料`, e);
      throw new Reason("暂时读不到这部番的资料，请稍后再试");
    }
    if (ani?.ova) throw new Reason("暂不支持剧场版和 OVA");
    if (!ani || subjectOf(ani) !== show.id) throw new Reason("暂时读不到这部番的资料，请稍后再试");
    // ani-rss 不认识「第2期」。
    const season = ani.season > 1 ? ani.season : Number(/第 ?(\d+) ?[季期]/.exec(`${show.title} ${ani.jpTitle}`)?.[1]) || ani.season;
    // 一个文件夹只属于一个条目：同一季分两次播出时番名和季都一样，混在一起会把看过的集记到另一部上。
    const isFree = (title) => {
      const folder = folderOf(title, season);
      return !subs.some((sub) => folderOf(sub.title, sub.season) === folder)
        && (owners[folder] ? owners[folder].subject === show.id : !files.has(folder));
    };
    // 退订过又回来的，接着用原来的文件夹。
    const suffix = `/Season ${season}`, before = Object.keys(owners).find((folder) => owners[folder].subject === show.id && folder.endsWith(suffix));
    const titles = [before?.slice(0, -suffix.length), cleanTitle(ani.title), cleanTitle(show.title), `${cleanTitle(show.title, 40)} ${show.id}`];
    // 集数资料可能还没填全，按少的算会提前停。
    ani = { ...ani, season, title: titles.find((title) => title && isFree(title)) ?? titles.at(-1), totalEpisodeNumber: Math.max(ani.totalEpisodeNumber, show.eps ?? 0) };
    return ani;
  };

  const option = await choose({ ...show, chapters, watched }, draft);
  const old = option.last > LONG ? option.episodes.filter((n) => n < option.last) : [];
  // 退订会清掉下载记录，已经在文件夹里的集不能再下一遍。
  const kept = files.get(folderOf(ani.title, ani.season))?.keys() ?? [];
  const ready = { ...subscription(ani, option), exclude: [...EXCLUDE, strangers(limitOf(ani.totalEpisodeNumber, chapters), option.offset)], enable: true,
    currentEpisodeNumber: option.episodes.length, notDownload: [...new Set([...watched, ...kept, ...old])].sort((a, b) => a - b) };
  if (!isComplete(ready)) throw new Reason("暂时读不到这部番的资料，请稍后再试");
  try { await aroha.service.call("addAni", { body: ready, timeout: 30 }); } catch (e) {
    aroha.log(`${show.id} 添加`, e);
    // 也可能其实加上了，只是没等到答复。
    if (!(await subscriptions(service.own)).some((sub) => subjectOf(sub) === show.id)) throw new Reason("没有添加成功，请稍后再试");
  }
  if (service.own) remember([ready]);

  const { language, missing, last } = option;
  return [
    language === 1 && "暂时只有繁体字幕", language === 2 && "可能没有中文字幕",
    old.length > 0 && `从第 ${last} 集开始下载`,
    missing.length > 0 && (missing.length > 5 ? `有 ${missing.length} 集暂时没有资源` : `第 ${missing.join("、")} 集暂时没有资源`),
  ].filter(Boolean).join("，");
}

// ———— 数据 ————

let service = { state: "starting", own: true };
let subs = [], downloads = [], followed = [], watched = null, files = new Map();
let schedule = null; // { at, shows: Map }
let tasks = null; // 上次读到的下载，用来看有没有变化
let loads = 0, timer = 0, lookUntil = 0;
const moves = new Map(); // 每个下载上次有进展的时间

/** 自己的每个文件夹属于哪个条目。先到先得，退订以后也记着。 */
function remember(list) {
  const before = aroha.settings.get("folders") ?? {}, owners = { ...before };
  for (const sub of list) {
    const folder = folderOf(sub.title, sub.season), subject = subjectOf(sub), owner = before[folder];
    if (!owner || owner.subject === subject) owners[folder] = { subject, title: schedule?.shows.get(subject)?.title ?? owner?.title ?? "" };
  }
  if (JSON.stringify(owners) !== JSON.stringify(before)) aroha.settings.set("folders", owners);
  return owners;
}

const ownerOf = (sub) => aroha.settings.get("folders")?.[folderOf(sub.title, sub.season)];
/** 这部番下载好的集：集号 → 文件。文件夹属于别的条目时一集也不算，下载时会挡掉的集号也不算。 */
function filesOf(sub) {
  if (ownerOf(sub)?.subject !== subjectOf(sub)) return new Map();
  const { totalEpisodeNumber: total, offset, exclude } = sub, found = files.get(folderOf(sub.title, sub.season)) ?? new Map();
  const isLimited = total > 0 && total <= LONG && exclude.includes(strangers(total, offset));
  return isLimited ? new Map([...found].filter(([episode]) => episode <= total)) : found;
}

/** 在这里按过「暂停」的订阅。ani-rss 下完也会自己关掉订阅，只看开关分不出来。 */
const pausedHere = () => aroha.settings.get("paused") ?? [];
function notePause(id, value) {
  const before = pausedHere();
  if (before.includes(id) !== value) aroha.settings.set("paused", value ? [...before, id] : before.filter((one) => one !== id));
}

/** 「番名/Season 2/[字幕组] 番名 S02E05.mkv」→ 文件夹 → 集号 → 文件。还没改好名字的先不算。遇到同名文件时，应用会改成「… S02E05 (2).mkv」。 */
function shelve(list) {
  const shelf = new Map();
  for (const file of list) {
    const parts = file.path.normalize("NFC").split("/"), name = / S(\d+)E(\d+)(?: \(\d+\))?\.[^.]+$/.exec(parts.at(-1));
    const [season, episode] = [Number(name?.[1]), Number(name?.[2])], folder = parts.slice(-3, -1).join("/");
    if (parts.length < 3 || !(episode > 0) || parts.at(-2) !== `Season ${season}`) continue;
    if (!shelf.has(folder)) shelf.set(folder, new Map());
    const same = shelf.get(folder).get(episode);
    if (!same || file.date > same.date) shelf.get(folder).set(episode, { ...file, season, episode });
  }
  return shelf;
}

async function readSchedule() {
  if (schedule && Date.now() - schedule.at < 60 * MINUTE) return;
  try {
    const r = await aroha.fetch(SCHEDULE);
    if (r.status !== 200) throw new Error(`HTTP ${r.status}`);
    schedule = { at: Date.now(), shows: new Map(JSON.parse(r.text).shows.map((show) => [show.id, show])) };
  } catch (e) { aroha.log("时间表打不开", e); }
}

/** 有新的下载、下完了或者改好了名字，就返回 true。 */
async function readDownloads() {
  const now = Date.now(), before = tasks, all = (await aroha.service.call("torrentsInfos")) ?? [];
  tasks = all.map((task) => [task.hash, task.name, task.progress >= 100].join()).join("\n");
  downloads = all.filter((task) => !(task.progress >= 100)).map((task) => {
    // 排队：Transmission 写 3，qBittorrent 写 queuedDL。
    const { completed, status } = task, last = moves.get(task.hash), isQueued = status === 3 || task.state === "queuedDL";
    const since = last?.completed === completed && last.status === status ? last.since : now;
    moves.set(task.hash, { completed, status, since });
    return { ...task, isQueued, isStuck: !isQueued && now - since > 10 * MINUTE };
  }).sort((a, b) => a.isQueued - b.isQueued);
  if (before === null || tasks === before) return false;
  // 下完以后要过一会儿才改好名字，那时才能列进「可以看了」。
  lookUntil = Math.max(lookUntil, now + 2 * MINUTE);
  return true;
}

async function readWatched(subjects) {
  const all = {};
  for (let i = 0; i < subjects.length; i += 200) Object.assign(all, await aroha.library.watched(subjects.slice(i, i + 200)));
  return new Map(Object.entries(all).map(([subject, list]) => [Number(subject), new Set(list)]));
}

/** 订阅以后变了的：总集数加了，或者又在别处看过几集。 */
async function keepUp() {
  for (const sub of subs) {
    const eps = schedule?.shows.get(subjectOf(sub))?.eps ?? 0, { totalEpisodeNumber: total, offset, exclude } = sub, change = {};
    if (eps > total) {
      // 按原来的总集数下完停掉的，接着下。用户暂停的不动。
      if (!sub.enable && stateOf(sub) !== "paused") change.enable = true;
      const before = total > 0 && total <= LONG && strangers(total, offset);
      Object.assign(change, { totalEpisodeNumber: eps, exclude: exclude.map((rule) => rule === before ? strangers(eps <= LONG ? eps : 0, offset) : rule) });
    }
    if (sub.enable || change.enable) {
      const have = filesOf({ ...sub, ...change });
      const more = [...watched?.get(subjectOf(sub)) ?? []].filter((n) => !sub.notDownload.includes(n) && !have.has(n));
      if (more.length) change.notDownload = [...sub.notDownload, ...more];
    }
    if (!Object.keys(change).length) continue;
    Object.assign(sub, change);
    // 不改开关时不带 enable：读列表以后用户可能刚点了暂停。
    await aroha.service.call("setAni", { body: { ...sub, enable: change.enable } }).catch((e) => aroha.log(`${sub.title} 更新`, e));
  }
}

/** false：又有新的一次在读，这次的结果作废。 */
async function load() {
  const turn = ++loads, { own } = service;
  const quietly = (work, fallback) => work.catch((e) => { aroha.log("读取", e); return fallback; });
  const [list, shelf, following] = await Promise.all([
    subscriptions(own).catch((e) => { aroha.log("订阅列表", e); throw new Error("订阅列表暂时打不开，请稍后再试"); }),
    own ? quietly(aroha.service.files().then(shelve), new Map()) : new Map(),
    quietly(aroha.library.following(), followed), quietly(readDownloads()), readSchedule()]);
  const seen = own ? await quietly(readWatched([...new Set(list.map(subjectOf))].filter(Boolean)), null) : null;
  if (turn !== loads) return false;
  [subs, files, followed, watched] = [list, shelf, following, seen];
  // 已经退订的，和又在别处打开了的，不用再记着。
  const paused = pausedHere(), still = paused.filter((id) => working.has(id) || subs.some((sub) => sub.id === id && !sub.enable));
  if (still.length < paused.length) aroha.settings.set("paused", still);
  if (own) {
    remember(subs);
    await keepUp();
  }
  return turn === loads;
}

const isUpcoming = ({ airings: [next] }) => next?.episode === 1 && Date.parse(next.at ?? next.date) > Date.now();

function nameOf(sub) {
  const subject = subjectOf(sub);
  return (schedule?.shows.get(subject)?.title || followed.find((work) => work.subject === subject)?.title || (service.own && ownerOf(sub)?.title)
    || withoutYear(sub.title) + (sub.season > 1 ? ` 第${"零一二三四五六七八九十"[sub.season] ?? ` ${sub.season} `}季` : "")).slice(0, 100);
}

const imageOf = (sub) => schedule?.shows.get(subjectOf(sub))?.image || sub.image?.replace("/r/800/", "/r/400/") || null;

function subOf(task) {
  const folder = (task.savePath ?? task.downloadDir ?? "").normalize("NFC").split("/").slice(-2).join("/");
  return subs.find((sub) => folderOf(sub.title, sub.season) === folder)
    ?? subs.find((sub) => task.name.includes(`${withoutYear(sub.title)} S${String(sub.season).padStart(2, "0")}E`));
}

/** ani-rss 在最后一集加入下载时就停掉订阅，所以停着的有三种：用户暂停、最后一集还在下、下完了。在别处暂停的按集数猜。 */
function stateOf(sub) {
  if (sub.enable) return "on";
  if (pausedHere().includes(sub.id)) return "paused";
  const { totalEpisodeNumber: total, currentEpisodeNumber: count } = sub;
  const skipped = new Set(sub.notDownload.filter((n) => n >= 1 && n <= total));
  if (!total || (count < total && skipped.size < total)) return "paused";
  return downloads.some((task) => subOf(task) === sub) ? "ending" : "done";
}

// ———— 页面 ————

const POSTER = 138, GAP = 18;
let selected = null, showsOthers = null, isChecking = false;
const working = new Set(); // 正在暂停、继续或退订的订阅
const jobs = new Map(); // 条目 → "busy"，或者失败的原因
let queue = Promise.resolve();

const text = (value, style, tone, more) => ({ type: "text", text: value, style, tone, ...more });
const chunks = (list, size) => Array.from({ length: Math.ceil(list.length / size) }, (_, i) => list.slice(i * size, (i + 1) * size));
const section = (title, gap, rows) => ({ type: "column", gap: 16, children: [text(title, "heading"), { type: "column", gap, children: rows }] });
const size = (bytes) => bytes >= 1 << 30 ? `${(bytes / (1 << 30)).toFixed(1)} GB` : `${Math.max(1, Math.round(bytes / (1 << 20)))} MB`;

/** 有下载或正在检查新集时每 3 秒读一次，没有就每分钟看一眼。离开页面就停。 */
function follow(page) {
  clearTimeout(timer);
  if (service.state !== "running") return;
  timer = setTimeout(async () => {
    if (!page.isOpen) return;
    try {
      if (!(await readDownloads()) || await load()) page.redraw();
    } catch (e) { aroha.log("下载进度", e); }
    follow(page);
  }, downloads.length || isChecking || Date.now() < lookUntil ? 3000 : MINUTE);
}

async function open(page) {
  service = aroha.service.status();
  if (service.state === "running" && !(await load())) return;
  page.show(() => view(page));
  follow(page);
}

async function refresh(page) {
  if (page.isOpen) await open(page);
}

/** 订阅一个一个来，同时做会被资源网站限制。 */
function onSubscribe(page, show) {
  if (jobs.get(show.id) === "busy") return;
  jobs.set(show.id, "busy");
  page.redraw();
  queue = queue.then(async () => {
    try {
      const note = await subscribe(show);
      if (note) aroha.toast(`已订阅「${show.title}」，${note}`);
      jobs.delete(show.id);
      lookUntil = Date.now() + 2 * MINUTE;
      await refresh(page);
    } catch (e) {
      if (!(e instanceof Reason)) aroha.log(`订阅 ${show.id}`, e);
      if (jobs.has(show.id)) jobs.set(show.id, e instanceof Reason ? e.message : "没有成功，请稍后再试");
    }
    page.redraw();
  });
  return queue;
}

async function onChange(page, sub, problem, work) {
  if (working.has(sub.id)) return;
  working.add(sub.id);
  page.redraw();
  try { await work(); } catch (e) {
    aroha.log(sub.title, e);
    throw new Error(problem);
  } finally {
    working.delete(sub.id);
    page.redraw();
  }
  selected = null;
  await refresh(page);
}

const enable = (page, sub, value) => onChange(page, sub, value ? "没有继续成功，请稍后再试" : "没有暂停成功，请稍后再试", async () => {
  await aroha.service.call("batchEnable", { query: { value }, body: [sub.id] });
  notePause(sub.id, !value);
  if (!value) return;
  lookUntil = Date.now() + 2 * MINUTE;
  // 正在检查别的番时会拒绝，过一会儿它自己也会查。
  await aroha.service.call("refreshAni", { body: { id: sub.id } }).catch(() => {});
});
const unsubscribe = (page, sub) => onChange(page, sub, "没有退订成功，请稍后再试", async () => {
  await aroha.service.call("deleteAni", { body: [sub.id] });
  notePause(sub.id, false);
});

async function checkNow(page) {
  const before = new Set(moves.keys());
  isChecking = true;
  page.redraw();
  follow(page);
  try {
    // 已经在检查时会拒绝，那就等那一次。
    await aroha.service.call("refreshAll").catch((e) => aroha.log("检查新集", e));
    do await sleep(2000); while (page.isOpen && (await aroha.service.call("rssStatus"))?.running);
  } finally {
    isChecking = false;
    page.redraw();
  }
  if (!page.isOpen) return;
  await open(page);
  if ([...moves.keys()].every((hash) => before.has(hash))) aroha.toast("暂时没有新集");
}

/** 每部番一行：最早没看过的那一集。 */
function readyRows() {
  if (!watched) return [];
  return subs.map((sub) => {
    const seen = watched.get(subjectOf(sub));
    const left = seen ? [...filesOf(sub).values()].filter((file) => !seen.has(file.episode)) : [];
    return { sub, left: left.sort((a, b) => a.episode - b.episode), date: Math.max(...left.map((file) => file.date)) };
  }).filter(({ left }) => left.length).sort((a, b) => b.date - a.date).map(({ sub, left: [file, ...more] }) => {
    const name = nameOf(sub), { path, season, episode } = file;
    const play = () => aroha.service.play({ path, subject: subjectOf(sub), title: withoutSeason(name), season, episode });
    return { type: "row", gap: 14, grow: true, label: `播放 ${name} 第 ${episode} 集`, onTap: play, children: [
      { type: "poster", image: imageOf(sub), width: 44 },
      { type: "column", gap: 8, grow: true, children: [
        text(name, "label", "primary", { bold: true, lines: 1 }),
        text(`第 ${episode} 集${more.length ? `，后面还有 ${more.length} 集` : ""}`, "small", "tertiary")] },
      { type: "button", style: "plain", symbol: "play.fill", label: "播放", onTap: play }] };
  });
}

function downloadRow(task) {
  const sub = subOf(task), episode = / S\d+E(\d+)/.exec(task.name)?.[1];
  const title = sub ? nameOf(sub) : task.name.replace(/^\[[^\]]*] ?/, "").replace(/ S\d+E\d+.*$/, "");
  const detail = task.isQueued ? "排队中" : task.isStuck ? "暂时没有人分享，会继续试" : task.size > 1 ? size(task.size) : "正在找资源";
  return { type: "row", gap: 14, grow: true, children: [
    { type: "poster", image: sub && imageOf(sub), width: 44 },
    { type: "column", gap: 8, grow: true, children: [
      { type: "row", gap: 16, align: "baseline", children: [
        text(title.slice(0, 200), "label", "primary", { bold: true, lines: 1, grow: true }), text(`${Math.floor(task.progress ?? 0)}%`, "label", "secondary")] },
      { type: "progress", value: (task.progress ?? 0) / 100, track: true },
      text([episode && `第 ${Number(episode)} 集`, detail].filter(Boolean).join(" · "), "small", "tertiary", { lines: 1 })] }] };
}

function countOf(sub, state) {
  const total = sub.totalEpisodeNumber, have = new Set([...sub.notDownload, ...filesOf(sub).keys()]);
  const latest = Math.max(sub.currentEpisodeNumber, ...have);
  if (!latest) return total ? `共 ${total} 集` : "等第一集";
  if (latest < total || !total) return total ? `第 ${latest} / ${total} 集` : `第 ${latest} 集`;
  // 最后一集都有了却没停下：前面有几集一直没有资源。
  const left = total - [...have].filter((n) => n >= 1 && n <= total).length;
  const isWaiting = service.own && state === "on" && left > 0 && total <= LONG && !downloads.some((task) => subOf(task) === sub);
  return isWaiting ? `共 ${total} 集，还缺 ${left} 集` : `第 ${latest} / ${Math.max(total, latest)} 集`;
}

function subscribedCard(page, sub) {
  const isOpen = selected === sub.id, state = stateOf(sub), name = nameOf(sub);
  const action = (title, run) => text(title, "small", "secondary", { bold: true, onTap: run });
  return { type: "column", gap: 9, width: POSTER, children: [
    { type: "poster", image: imageOf(sub), width: POSTER, badge: { paused: "已暂停", done: "已下完" }[state], dim: state === "paused" && !isOpen, label: name, onTap: () => {
      selected = isOpen ? null : sub.id;
      page.redraw();
    } },
    { type: "column", gap: 3, children: [
      text(name, "label", "primary", { lines: 1 }),
      working.has(sub.id) ? text("处理中", "small", "tertiary")
        : !isOpen ? text(countOf(sub, state), "small", "tertiary")
        : { type: "row", gap: 12, children: [
          state === "on" && action("暂停", () => enable(page, sub, false)), state === "paused" && action("继续", () => enable(page, sub, true)),
          action("退订", () => unsubscribe(page, sub))] }] }] };
}

function availableCard(page, show) {
  const job = jobs.get(show.id);
  return { type: "column", gap: 9, width: POSTER, children: [
    { type: "poster", image: show.image, width: POSTER },
    text(show.title, "label", "primary", { lines: 1 }),
    job === "busy" ? { type: "button", style: "plain", title: "处理中", busy: true }
      : { type: "button", title: "订阅", symbol: "plus", label: `订阅 ${show.title}`, onTap: () => onSubscribe(page, show) },
    job && job !== "busy" && text(job, "small", "secondary", { lines: 3 })] };
}

function posterRows(page, cards) {
  const perRow = Math.max(1, Math.floor((page.width + GAP) / (POSTER + GAP)));
  return chunks(cards, perRow).map((row) => ({ type: "row", gap: GAP, align: "top", children: row }));
}

function pairs(page, rows) {
  const columns = page.width >= 760 ? 2 : 1;
  return chunks(rows, columns).map((row) => ({
    type: "row", gap: 48, align: "top", children: [...row, row.length < columns && { type: "column", grow: true, children: [] }] }));
}

function setup() {
  const { state, own, done, total, message, notice } = service, symbol = "arrow.down.circle";
  if (state === "none") {
    return { type: "empty", symbol, title: "新一集出来就自动下载", text: "点一下就能装好，要下载约 115 MB。", children: [
      { type: "button", title: "开始使用", onTap: () => aroha.service.install() },
      { type: "button", style: "plain", title: "我已经有 ani-rss", onTap: () => aroha.service.connect() },
      notice && text(notice, "small", "tertiary")] };
  }
  if (state === "failed") {
    return { type: "empty", symbol: "exclamationmark.circle", title: message ?? "出了点问题，请再试一次", children: [
      { type: "button", title: own && done >= total ? "重新启动" : "再试一次", onTap: () => aroha.service.restart() }] };
  }
  const isLoading = state === "installing" && !(total > 0 && done >= total);
  return { type: "empty", symbol, title: "正在准备", text: !isLoading ? "快好了" : total ? `已下载 ${done} MB，共 ${total} MB` : "马上开始下载", children: [
    state === "installing" && { type: "progress", width: 320, value: total ? done / total : 0, track: true }] };
}

function view(page) {
  if (service.state !== "running") return setup();
  const active = subs.filter((sub) => sub.enable).length, have = new Set(subs.map(subjectOf));
  const order = { on: 0, ending: 0, paused: 1, done: 2 };
  const sorted = subs.map((sub) => [order[stateOf(sub)], sub]).sort(([a], [b]) => a - b).map(([, sub]) => sub);
  const ready = readyRows();
  // 只列还在播的，播完的番不用等新一集。
  const shows = [...schedule?.shows.values() ?? []].filter((show) => !have.has(show.id));
  const wanted = followed.map((work) => shows.find((show) => show.id === work.subject)).filter(Boolean);
  const others = shows.filter((show) => !wanted.includes(show) && !isUpcoming(show)).sort((a, b) => b.watchers - a.watchers);
  // 什么都没有时直接列出来，不用再点一下。
  const isExpanded = showsOthers ?? !(subs.length || wanted.length);
  return [
    { type: "column", gap: 6, children: [
      { type: "row", gap: 14, children: [
        text(active ? `${active} 部番有新集就自动下载` : "订阅以后，新一集出来就自动下载", "body", "secondary", { lines: 1 }), { type: "spacer" },
        service.own && { type: "button", style: "plain", symbol: "folder", label: "打开下载文件夹", onTap: () => aroha.service.openFolder() },
        subs.length > 0 && { type: "button", style: "plain", symbol: "arrow.clockwise", label: "现在就检查新集", busy: isChecking, onTap: () => checkNow(page) }] },
      service.notice && text(service.notice, "label", "secondary")] },
    ready.length > 0 && section("可以看了", 18, pairs(page, ready)),
    // 刚订阅一部番会一下子多出十几集，排队的先不列。
    downloads.length > 0 && section("正在下载", 18, [pairs(page, downloads.slice(0, 8).map(downloadRow)),
      downloads.length > 8 && text(`还有 ${downloads.length - 8} 集在排队`, "small", "tertiary")]),
    subs.length > 0 && section("已订阅", 22, posterRows(page, sorted.map((sub) => subscribedCard(page, sub)))),
    wanted.length > 0 && section("在追，还没订阅", 22, posterRows(page, wanted.map((show) => availableCard(page, show)))),
    others.length > 0 && { type: "button", style: "more", title: "其他正在播出的番", symbol: isExpanded ? "chevron.up" : "chevron.down", onTap: () => {
      showsOthers = !isExpanded;
      page.redraw();
    } },
    // 每行单独一个零件，滚到了才加载海报。
    others.length > 0 && isExpanded && posterRows(page, others.map((show) => availableCard(page, show))),
    !schedule && text("正在播出的番暂时读不到，按 ⌘R 再试", "small", "tertiary"),
  ];
}

aroha.pages.add({ id: "auto", title: "自动追番", symbol: "arrow.down.circle" }, open);
