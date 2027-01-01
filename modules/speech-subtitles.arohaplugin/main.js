// 语音识别字幕。取音频、找静音处切开、换算成影片时间都由应用做，这里决定先听哪一段，再把各段拼成字幕。
const TRACK = "speech";
/** 改了保存的内容就加一，旧的结果不再使用。整理办法改了不用动，存的是没整理过的。 */
const VERSION = 2;
/** 第一段短一点，字幕早些出来。补到已经听过的地方时多要一点，切点就不会落在空当里。 */
const FIRST = 60, STRETCH = 240, OVERLAP = 20;

const LANGUAGES = [
  ["", "自动识别"], ["ja", "日语"], ["en", "英语"], ["zh", "中文"], ["ko", "韩语"], ["fr", "法语"], ["de", "德语"], ["es", "西班牙语"],
  ["pt", "葡萄牙语"], ["it", "意大利语"], ["ru", "俄语"], ["th", "泰语"], ["vi", "越南语"], ["hi", "印地语"], ["ar", "阿拉伯语"],
].map(([value, label]) => ({ value, label }));

/** 识别模型在没人说话的地方常写出的句子，来自它学过的视频。 */
const INVENTED = [
  /^(最後まで)?ご(視聴|清聴)(いただき)?(まして)?(、)?(誠に)?ありがとうございま(した|す)$/, /^チャンネル登録(と高評価)?(を)?(よろしく)?お願い(し|いたし)ます$/, /^字幕.{0,12}(作成|制作|提供)/,
  /^thanks?( you)?( so much| very much)? for watching$/i, /^(please )?(like and )?subscribe( to (my|the|our) channel)?$/i, /^subtitles? by\b/i, /amara\.org/i,
  /^(感谢|謝謝|谢谢|感謝)(大家|您|你们|你們)?(的)?(观看|觀看|收看|收听|收聽)$/, /请不吝点赞|請不吝點贊|明镜与点点|明鏡與點點/, /^字幕(由|志愿者|志願者|by)/i,
  /^(시청해 ?주셔서|봐 ?주셔서) ?감사합니다$/,
];

let film = null;
let job = null;
let page = null;
let problem = "";

const setting = (key, fallback) => aroha.settings.get(key) ?? fallback;
const language = () => LANGUAGES.find((l) => l.value === setting("language", "")) ?? LANGUAGES[0];
const redraw = () => { if (page?.isOpen) page.redraw(); };
const count = (text, pattern) => (text.match(pattern) ?? []).length;

/** 53 位散列，只用来认出同一部影片。 */
function hash(text) {
  let a = 0xdeadbeef, b = 0x41c6ce57;
  for (let i = 0; i < text.length; i++) {
    const c = text.charCodeAt(i);
    a = Math.imul(a ^ c, 2654435761);
    b = Math.imul(b ^ c, 1597334677);
  }
  a = Math.imul(a ^ (a >>> 16), 2246822507) ^ Math.imul(b ^ (b >>> 13), 3266489909);
  b = Math.imul(b ^ (b >>> 16), 2246822507) ^ Math.imul(a ^ (a >>> 13), 3266489909);
  return (4294967296 * (2097151 & b) + (a >>> 0)).toString(36);
}

// MARK: 整理成字幕

const bare = (text) => text.toLowerCase().replace(/[\s\p{P}\p{S}]/gu, "");
/** 汉字、假名和谚文比拉丁字母宽，也读得慢。 */
const weight = (text) => text.length + count(text, /[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]/gu);

/** 一句里反复同一段是模型卡住了，留两遍。 */
const unloop = (text) => text.replace(/(.{2,30}?)\1{4,}/gsu, "$1$1").replace(/(.)\1{9,}/gsu, "$1$1$1$1");

/** 太长的一句按标点拆开，时间按字数分。 */
function split({ start, end, text }) {
  const limit = 84;
  if (weight(text) <= limit) return [{ start, end, text }];
  const pieces = [];
  for (const part of text.match(/[^。！？!?…，、,;；]+[。！？!?…，、,;；」』”"]*\s*|[^]/gu) ?? [text]) {
    const last = pieces.length - 1;
    if (last >= 0 && weight(pieces[last] + part) <= limit) pieces[last] += part; else pieces.push(part);
  }
  // 没有标点的，在空格处断开，连空格也没有就硬断。
  const short = pieces.flatMap((piece) => {
    const list = [];
    while (weight(piece) > limit * 1.3) {
      let at = piece.length;
      while (weight(piece.slice(0, at)) > limit) at -= 1;
      const space = piece.lastIndexOf(" ", at);
      if (space > at / 2) at = space;
      list.push(piece.slice(0, at));
      piece = piece.slice(at);
    }
    return [...list, piece];
  }).map((piece) => piece.trim()).filter(Boolean);
  const all = short.reduce((sum, piece) => sum + weight(piece), 0);
  let at = start;
  return short.map((piece) => {
    const from = at;
    at += (end - start) * weight(piece) / all;
    return { start: from, end: at, text: piece };
  });
}

/** 从各段的原始结果得到能看的字幕：去掉没人说话时编出来的、接缝处重复的和卡住的，时间不重叠。 */
function tidy(raw) {
  const list = raw.map(([start, end, text, noSpeech, quiet]) => ({ start, end, text: unloop(text.trim()), noSpeech, quiet }))
    .filter((s) => bare(s.text) && s.end > s.start).sort((a, b) => a.start - b.start || a.end - b.end);
  const invented = (s) => INVENTED.some((pattern) => pattern.test(s.text.replace(/[\s。.!！…♪]+$/u, "").trim()));
  const times = new Map();
  for (const s of list) times.set(bare(s.text), (times.get(bare(s.text)) ?? 0) + 1);
  // 实测真话的 noSpeech 都在 0.55 以下。音乐里编出来的在 0.6 以上，还常常反复同一句。
  const heard = list.filter((s) => {
    const doubt = s.noSpeech ?? (s.quiet ? 1 : 0), again = times.get(bare(s.text)) > 1;
    if (doubt > 0.8 || (doubt > 0.55 && (s.quiet || again))) return false;
    return !invented(s) || !(s.quiet || doubt > 0.5 || again);
  });

  const kept = [];
  let run = 0;
  for (const s of heard) {
    const before = kept[kept.length - 1];
    if (before) {
      const a = bare(before.text), b = bare(s.text), shared = before.end - s.start;
      // 两段音频的接缝处会各听到一次。
      if (shared > 0.5 * Math.min(before.end - before.start, s.end - s.start) && (a.includes(b) || b.includes(a))) {
        if (b.length > a.length) before.text = s.text;
        before.end = Math.max(before.end, s.end);
        continue;
      }
      run = a === b && s.start - before.end < 3 ? run + 1 : 0;
      // 连着喊两三声是有的，再多就是卡住了。
      if (run >= 3) continue;
    }
    kept.push({ start: s.start, end: s.end, text: s.text });
  }

  const cues = [];
  for (const s of kept.flatMap(split)) {
    // 模型常把后面的静音也算进一句里，很短的一句又一闪就没了。
    s.end = Math.min(Math.max(s.end + 0.2, s.start + 1), s.start + Math.max(4, weight(s.text) * 0.25));
    const before = cues[cues.length - 1];
    if (before && before.end > s.start) {
      if (s.start - before.start >= 0.4) before.end = s.start; else s.start = before.end;
    }
    if (s.end - s.start >= 0.1) cues.push(s);
  }
  return cues;
}

// MARK: 先听哪一段

/** `heard` 是听过的时间，[[从, 到]]，按时间排好。 */
function cover(heard, from, to) {
  const list = [...heard, [from, to]].sort((a, b) => a[0] - b[0]), out = [];
  for (const [a, b] of list) {
    const last = out[out.length - 1];
    if (last && a <= last[1] + 0.5) last[1] = Math.max(last[1], b); else out.push([a, b]);
  }
  return out;
}

function gaps(heard, length) {
  const out = [];
  let at = 0;
  for (const [a, b] of heard) {
    if (a - at > 0.5) out.push([at, a]);
    at = Math.max(at, b);
  }
  if (length - at > 0.5) out.push([at, length]);
  return out;
}

/** 从正在看的地方往后听，到了片尾再回来听前面。 */
function next(work) {
  const list = gaps(work.heard, work.length), at = aroha.player.position;
  const gap = list.find(([, to]) => to > at) ?? list[0];
  if (!gap) return null;
  const [start, end] = gap;
  // 离上一段不远就接着听，不留零碎的空当。
  const from = at - start > STRETCH && at < end ? Math.max(start, at - 2) : start;
  const want = work.heard.length ? STRETCH : FIRST, rest = end - from;
  const closing = rest <= want + OVERLAP;
  return { from, length: closing ? rest + (end < work.length ? OVERLAP : 0) : want, end };
}

// MARK: 识别

const canceled = (work) => work.stopped || work.film !== aroha.player.film;
const resultKey = (work) => `speech:${VERSION}:${hash(work.film)}:${work.language.value || "auto"}`;
const recordKey = (id) => "film:" + hash(id);
const heardShare = (work) => work.length > 0 ? Math.min(1, work.heard.reduce((sum, [a, b]) => sum + b - a, 0) / work.length) : 0;

function spoken(work) {
  if (work.language.value) return work.language.value;
  const text = work.segments.map((s) => s[2]).join("");
  const kana = count(text, /[\p{Script=Hiragana}\p{Script=Katakana}]/gu), hangul = count(text, /\p{Script=Hangul}/gu), han = count(text, /\p{Script=Han}/gu);
  if (kana > text.length * 0.1) return "ja";
  if (hangul > text.length * 0.2) return "ko";
  return han > text.length * 0.4 ? "zh" : undefined;
}

/** 重新识别时，还没听到的地方先用旧的。 */
const known = (work) => work.old
  ? [...work.segments, ...work.old.segments.filter((s) => !work.heard.some(([a, b]) => s[0] >= a && s[0] < b))] : work.segments;

function publish(work) {
  if (work.film !== aroha.player.film) return;
  const cues = tidy(known(work));
  if (!cues.length) return;
  const code = spoken(work), name = LANGUAGES.find((l) => l.value && l.value === code)?.label;
  aroha.subtitles.add({ id: TRACK, title: name ? `${name} · 语音识别` : "语音识别", language: code, cues, select: work.select });
  work.select = undefined;
}

/** 影片只记最近一份识别完的，和它显示在哪里。 */
const remember = (work) => aroha.cache.set(recordKey(work.film), { language: work.language.value, slot: work.slot });

async function save(work) {
  try {
    const { heard, length, finished } = work.old ?? work;
    await aroha.cache.set(resultKey(work), { segments: known(work), heard, length, track: work.track, finished });
    if (finished) await remember(work);
  } catch (error) { aroha.log("cache: " + error.message); }
}

const makeWork = (id, spokenLanguage) => ({
  film: id, language: spokenLanguage, segments: [], heard: [], length: aroha.player.duration, track: null, old: null,
  finished: false, running: false, stopped: false, slot: "off",
});

function fill(work, { segments, heard, length, track, finished }) {
  Object.assign(work, { segments: [...segments], heard: heard.map((range) => [...range]), length, track, finished });
}

/** 上一段的结尾，让模型接得上人名和语气。编出来的和反复的不给，不然它会接着编。 */
const lead = (work, from) => [...new Set(work.segments.filter((s) => s[1] <= from + 1 && s[1] > from - 30 && !s[4] && (s[3] ?? 0) <= 0.5)
  .map((s) => s[2]))].join(" ").slice(-200);

async function listen(work) {
  for (let step; (step = next(work));) {
    const { from, length, end } = step;
    const reply = await aroha.ai.transcribe({ from, length, language: work.language.value || undefined, prompt: lead(work, from) });
    if (canceled(work)) return;
    // 用户换过音轨，以前听的不是这一条。
    if (work.track !== null && reply.track !== work.track) { work.segments = []; work.heard = []; }
    if (work.old && reply.track !== work.old.track) work.old = null;
    work.track = reply.track ?? "";
    // 没有往前走也算听过，不然会一直问同一段。
    let to = reply.to > from + 0.5 ? reply.to : from + length;
    if (reply.done) { work.length = Math.min(work.length, Math.max(to, from)); to = Math.max(to, work.length); }
    // 多要的那点已经有了，只留从空当里开始的。
    const mine = reply.segments.filter((s) => s.start < end).map((s) => [s.start, s.end, s.text, s.noSpeech ?? null, s.quiet === true]);
    work.segments.push(...mine);
    work.segments.sort((a, b) => a[0] - b[0]);
    work.heard = cover(work.heard, from, Math.min(to, Math.max(end, from + 0.6)));
    publish(work);
    redraw();
    await save(work);
    if (canceled(work)) return;
  }
  Object.assign(work, { finished: true, old: null });
  await save(work);
}

/** 本机识别要先下载模型，下载时不会有新结果来刷新面板。 */
function watchDownload(work) {
  if (job !== work || !work.running) return;
  if (aroha.ai.status().download !== undefined || work.downloading) redraw();
  work.downloading = aroha.ai.status().download !== undefined;
  setTimeout(() => watchDownload(work), 500);
}

async function start(again) {
  if (job?.running || !aroha.player.film) return;
  // 直播没有长度，刚打开的影片还没读到。
  if (!(aroha.player.duration > 0)) { problem = "影片长度未知"; return redraw(); }
  problem = "";
  const before = job;
  const work = Object.assign(makeWork(aroha.player.film, language()), { running: true, old: again ? before : null, ...place() });
  film = work.film;
  job = work;
  redraw();
  watchDownload(work);
  try {
    const stored = again ? undefined : await aroha.cache.get(resultKey(work));
    if (canceled(work)) return;
    if (stored) { fill(work, stored); publish(work); }
    if (!work.finished) await listen(work);
    if (job === work && work.finished && !tidy(work.segments).length) problem = "没有听到对白";
  } catch (error) {
    if (job === work && !canceled(work)) problem = error.message || "没有识别完，请再试一次";
  } finally {
    // 重新识别没有做完，剩下的还用原来的。
    if (work.old) {
      const { heard, length, track } = work.old;
      Object.assign(work, { segments: known(work), heard, length, track, finished: true, old: null });
    }
    work.running = false;
    redraw();
  }
}

function stop() {
  if (!job?.running) return;
  job.stopped = true;
  aroha.ai.cancel();
}

const ownTrack = () => aroha.subtitles.list().find((track) => track.own === TRACK);
const slotOf = (track) => track.selected ? "primary" : track.secondary ? "secondary" : "off";

/** 用户点了识别就要看到它，已经显示着的留在原处。 */
function place() {
  const own = ownTrack(), slot = own ? slotOf(own) : "off";
  return slot === "off" ? { slot: "primary", select: "primary" } : { slot };
}

let settling = 0;
/** 记住用户把它放在哪里、有没有关掉。换片和停用时轨道会消失，那不是用户关的，所以等它停下来，还在列表里才算。 */
function watchSlot() {
  clearTimeout(settling);
  const own = job;
  settling = setTimeout(async () => {
    const track = own && own === job && own.film === aroha.player.film && ownTrack();
    if (!track || own.slot === slotOf(track)) return;
    own.slot = slotOf(track);
    if (own.finished) await remember(own).catch((error) => aroha.log("cache: " + error.message));
  }, 500);
}

aroha.subtitles.onChange(watchSlot);

function leave() {
  stop();
  film = null; job = null; problem = "";
}

/** 以前识别完的直接放回上次的位置，不发请求。上次关掉了就只列在轨道里。 */
async function restore() {
  const id = aroha.player.film;
  if (!id || id === film) return;
  leave();
  film = id;
  const record = await aroha.cache.get(recordKey(id));
  const known = record && LANGUAGES.find((l) => l.value === record.language);
  if (!known) return;
  const work = makeWork(id, known), stored = await aroha.cache.get(resultKey(work));
  if (aroha.player.film !== id || job || !stored?.finished || !stored.length) return;
  fill(work, stored);
  work.slot = record.slot;
  if (work.slot !== "off") work.select = work.slot;
  job = work;
  publish(work);
  redraw();
}

aroha.onPlayback((event) => {
  if (event.type === "willLoad" || event.type === "ended") leave();
  else if (event.type === "started") restore();
});

// MARK: 面板

const note = (value) => ({ type: "text", text: value, style: "small", tone: "secondary" });

/** 用什么识别、要不要先下载模型。Aroha 2.4 和更早的版本没有 local，就不说。 */
function way(local, code) {
  if (local === undefined) return null;
  if (!local) return "用「AI 服务」里填的在线服务识别";
  return (code ? local.includes(code) : local.length > 0) ? "在本机识别，声音不上传" : "在本机识别，首次使用会下载约 40 MB 的模型";
}

function view() {
  const { transcribe, translate, download, local } = aroha.ai.status();
  // 2.3 没有 translate，也还不能在本机识别。
  if (!transcribe) return note(translate === undefined ? "未填写识别模型（设置 → AI 服务）" : "在「设置 → AI 服务」里把语音识别选成「本机识别」就能用，不用密钥");
  const running = job?.running === true, now = language();
  const mine = job && !running && job.language.value === now.value;
  const title = mine && job.finished ? "重新识别" : mine && job.heard.length ? "继续识别" : "识别";
  const loading = running && download !== undefined, share = !running ? 0 : loading ? download : heardShare(job);
  const words = loading ? `正在下载识别模型 ${Math.floor(share * 100)}%` : share > 0 ? `已识别 ${Math.floor(share * 100)}%` : "正在识别";
  return { type: "column", gap: 12, children: [
    { type: "select", title: "对白语言", disabled: running, selected: now.value, options: LANGUAGES,
      onChange: (value) => { aroha.settings.set("language", value); problem = ""; redraw(); } },
    running ? [
      { type: "progress", value: share, track: true, label: words },
      { type: "row", children: [
        note(words), { type: "spacer" },
        { type: "button", title: "取消", style: "more", symbol: "xmark", onTap: () => { stop(); redraw(); } },
      ] },
    ] : [
      { type: "button", title, symbol: "waveform", onTap: () => { start(mine && job.finished); } },
      way(local, now.value) && note(way(local, now.value)),
    ],
    problem && note(problem),
    job?.track && note(`音轨：${job.track}`),
  ] };
}

aroha.subtitles.panel({ title: "识别" }, (panel) => {
  page = panel;
  panel.show(view);
  // 模块在播放途中才打开时，没有「开始播放」可等。
  return restore();
});
