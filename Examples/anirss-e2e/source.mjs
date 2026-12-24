#!/usr/bin/env node
// Offline download source for ani-rss: videos, torrents (web seed), RSS and the site APIs, all on 127.0.0.1.
//   node source.mjs [--dir DIR] [--rate BYTES_PER_S] [--mb N] [--episodes N] [--tls-cert PEM --tls-key PEM] [--cache DIR]
// Prints one JSON line {"port","url","video"} once it listens. Exits on SIGTERM/SIGINT.
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import https from "node:https";
import os from "node:os";
import path from "node:path";
import { parseArgs } from "node:util";

const { values: opt } = parseArgs({
  options: {
    dir: { type: "string" },
    rate: { type: "string", default: "0" },
    mb: { type: "string", default: "6" },
    episodes: { type: "string", default: "2" },
    "tls-cert": { type: "string" },
    "tls-key": { type: "string" },
    port: { type: "string", default: "0" }, // to come back to the subscriptions of an earlier run
    cache: { type: "string" }, // ani-rss.jar and jre.tar.gz, served under /dl/
  },
});
const ownDir = !opt.dir;
const dir = path.resolve(opt.dir ?? fs.mkdtempSync(path.join(os.tmpdir(), "anirss-source-")));
fs.mkdirSync(dir, { recursive: true });

let rate = Number(opt.rate); // bytes per second over all file responses, 0 = unlimited
const megabytes = Number(opt.mb);
const PIECE = 256 * 1024;
const DAY = 86400000;
const startedAt = Date.now();
const hasFfmpeg = spawnSync("ffmpeg", ["-version"], { stdio: "ignore" }).status === 0;
const video = hasFfmpeg ? "ffmpeg" : "handmade-avi";
const ext = hasFfmpeg ? "mkv" : "avi";

// ---------- shows ----------
const groups = [
  {
    slug: "lolihouse", id: "501", name: "LoliHouse",
    title: (s, e) => `[LoliHouse] ${s.romaji} / ${s.nameCn} - ${e} [WebRip 1080p HEVC-10bit AAC][简繁内封字幕]`,
  },
  {
    slug: "beansub", id: "502", name: "豌豆字幕组",
    title: (s, e) => `[豌豆字幕组&风之圣殿字幕组][${s.nameCn}_${s.romaji}][${e}][简体][1080P][MP4]`,
  },
];
// numbered: episodes the groups count before this season. pack: only one whole-season release. published: at start.
const shows = new Map(
  [
    // Long enough for every episode the checks publish: a show that has all of them is switched off.
    { id: "900001", name: "星屑の配達人", nameCn: "星屑邮差", romaji: "Stardust Courier", totalEpisodes: 60 },
    { id: "900002", name: "雨宿り研究部", nameCn: "避雨研究社", romaji: "Rain Shelter Club" },
    { id: "900003", name: "潮騒図書館 第2期", nameCn: "潮汐图书馆 第二季", romaji: "Tide Library S2", numbered: 12, season: 2 },
    // The second half of the same season: Bangumi has a subject of its own, TMDB doesn't.
    { id: "900006", name: "潮騒図書館 第2期 後半", nameCn: "潮汐图书馆 第二季 下半", romaji: "Tide Library S2 Part 2", numbered: 24, season: 2 },
    // Bangumi counts this one from sort 0, and so does the group: its 00 is ep 1.
    { id: "900007", name: "零番ポスト", nameCn: "零号信箱", romaji: "Zero Post", numbered: -1, published: 3 },
    // Three episodes, and a special the group numbers 00, which is none of them. The third comes later.
    { id: "900008", name: "三夜の灯会", nameCn: "三夜灯会", romaji: "Three Lantern Nights", special: true, totalEpisodes: 3 },
    { id: "900004", name: "灯台守の休日", nameCn: "灯塔看守的假日", romaji: "Lighthouse Holiday", pack: true, published: 1 },
    { id: "900005", name: "名もなき星", nameCn: "无名之星", romaji: "Nameless Star", published: 0 },
    // Nobody subscribes these but the check that puts files of others there first.
    { id: "900009", name: "雨の日の合鍵", nameCn: "雨天的备用钥匙", romaji: "Spare Key", published: 0 },
    { id: "900010", name: "屋上の観測所", nameCn: "屋顶观测站", romaji: "Roof Observatory", published: 0 },
  ].map((s) => [s.id, { numbered: 0, season: 1, totalEpisodes: 12, ...s, tmdbId: Number(s.id) + 10000, episodes: [] }]),
);
const releases = new Map(); // info hash -> release
const files = new Map(); // file name -> release

function pad(n) {
  return String(n).padStart(2, "0");
}

// ---------- video ----------
// A video that is already there is kept: its torrent must not change for subscriptions of an earlier run.
function makeVideo(file, seed) {
  if (fs.existsSync(file)) return;
  if (hasFfmpeg) {
    // Noise keeps the bitrate up and makes every file different.
    const seconds = 20;
    const kbps = Math.round((megabytes * 8192) / seconds);
    const base = ["-hide_banner", "-loglevel", "error", "-nostdin", "-y",
      "-f", "lavfi", "-i", `testsrc2=size=640x360:rate=24:duration=${seconds}`,
      "-f", "lavfi", "-i", `sine=frequency=${300 + (seed % 700)}:duration=${seconds}`,
      "-vf", `noise=alls=60:allf=t+u:all_seed=${seed}`,
      "-fflags", "+bitexact", "-b:v", `${kbps}k`, "-maxrate", `${kbps}k`, "-bufsize", `${kbps}k`, "-c:a", "aac", "-shortest"];
    let result;
    for (const codec of [["-c:v", "libx264", "-preset", "ultrafast"], ["-c:v", "mpeg4"]]) {
      result = spawnSync("ffmpeg", [...base, ...codec, file], { encoding: "utf8" });
      if (result.status === 0) return;
    }
    throw new Error(`ffmpeg failed: ${result.stderr}`);
  }
  writeAvi(file, seed);
}

// Uncompressed 24-bit AVI, 160x120 at 10 fps.
function writeAvi(file, seed) {
  const width = 160, height = 120, fps = 10, frame = width * height * 3;
  const count = Math.max(1, Math.round((megabytes * 1048576) / frame));
  const u32 = (...n) => {
    const b = Buffer.alloc(n.length * 4);
    n.forEach((v, i) => b.writeUInt32LE(v >>> 0, i * 4));
    return b;
  };
  const chunk = (id, data) => Buffer.concat([Buffer.from(id), u32(data.length), data]);
  const list = (type, ...parts) => chunk("LIST", Buffer.concat([Buffer.from(type), ...parts]));
  const avih = u32(1e6 / fps, frame * fps, 0, 0x10, count, 0, 1, frame, width, height, 0, 0, 0, 0);
  const strh = Buffer.concat([Buffer.from("vidsDIB "), u32(0, 0, 0, 1, fps, 0, count, frame, 0xffffffff, 0, 0),
    u32(width | (height << 16))]);
  const strf = u32(40, width, height, 1 | (24 << 16), 0, frame, 0, 0, 0, 0);
  const frames = [], index = [];
  for (let i = 0, offset = 4; i < count; i++, offset += frame + 8) {
    const pixels = Buffer.alloc(frame);
    for (let p = 0; p < frame; p++) pixels[p] = (p + i * 7 + seed * 31) & 0xff;
    frames.push(chunk("00db", pixels));
    index.push(Buffer.from("00db"), u32(0x10, offset, frame));
  }
  const header = list("hdrl", chunk("avih", avih), list("strl", chunk("strh", strh), chunk("strf", strf)));
  const body = Buffer.concat([Buffer.from("AVI "), header, list("movi", ...frames), chunk("idx1", Buffer.concat(index))]);
  fs.writeFileSync(file, chunk("RIFF", body));
}

// ---------- torrent ----------
function bencode(value) {
  if (Buffer.isBuffer(value)) return Buffer.concat([Buffer.from(`${value.length}:`), value]);
  if (typeof value === "string") return bencode(Buffer.from(value));
  if (typeof value === "number") return Buffer.from(`i${value}e`);
  if (Array.isArray(value)) return Buffer.concat([Buffer.from("l"), ...value.map(bencode), Buffer.from("e")]);
  const keys = Object.keys(value).sort();
  return Buffer.concat([Buffer.from("d"), ...keys.flatMap((k) => [bencode(k), bencode(value[k])]), Buffer.from("e")]);
}
const sha = (algorithm, data) => createHash(algorithm).update(data).digest("hex");

let base = ""; // set once the port is known

function addEpisode(show, special = false) {
  const episode = special ? 0 : show.episodes.filter((made) => made[0].episode > 0).length + 1;
  // What the release says, which is not Bangumi's `ep` when the group goes on from the season before.
  const number = show.pack ? "[01-12 合集]" : pad(special ? 0 : episode + show.numbered);
  const made = groups.map((group, g) => {
    const title = show.pack
      ? `[${group.name}] ${show.romaji} / ${show.nameCn} ${number} [WebRip 1080p HEVC-10bit AAC][简繁内封字幕]`
      : group.title(show, number);
    const name = `${title.replace(/[/\\]/g, "-")}.${ext}`;
    const file = path.join(dir, `${show.id}-${group.slug}-${pad(episode)}.${ext}`);
    makeVideo(file, Number(show.id) * 100 + episode * 2 + g);
    const data = fs.readFileSync(file);
    const pieces = [];
    for (let at = 0; at < data.length; at += PIECE) {
      pieces.push(createHash("sha1").update(data.subarray(at, at + PIECE)).digest());
    }
    const info = { length: data.length, name, "piece length": PIECE, pieces: Buffer.concat(pieces), private: 1 };
    const hash = sha("sha1", bencode(info));
    // No tracker: the only peer is this server as a web seed.
    const torrent = bencode({ info, "url-list": [`${base}/files/${encodeURIComponent(name)}`] });
    const release = {
      subject: show.id, group: group.slug, episode, title, name, file, hash, torrent,
      size: data.length, sha256: sha("sha256", data),
      // One day apart, newest just before now. A special comes two weeks before episode 1: released a day before it, its
      // 00 could be episode 1 counted from 0, and the module refuses a show it can't tell.
      published: new Date(startedAt - DAY * 30 + DAY * (special ? -15 : episode)),
    };
    releases.set(hash, release);
    files.set(name, release);
    return release;
  });
  show.episodes.push(made);
  return made;
}

const releasesOf = (subject, slug) =>
  (shows.get(subject)?.episodes.flat() ?? []).filter((r) => !slug || r.group === slug).reverse();

// ---------- answers ----------
const xml = (s) => String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
const magnet = (r) => `magnet:?xt=urn:btih:${r.hash}&dn=${encodeURIComponent(r.title)}`;
const torrentUrl = (r) => `${base}/torrents/${r.hash}.torrent`;

function rss(channelTitle, list, mikan) {
  const items = list.map((r) => `<item>
<guid isPermaLink="false">${mikan ? xml(r.title) : r.hash}</guid>
<link>${base}/episode/${r.hash}</link>
<title>${xml(r.title)}</title>
<pubDate>${r.published.toUTCString()}</pubDate>
${mikan ? `<torrent xmlns="https://mikanani.me/0.1/"><link>${base}/episode/${r.hash}</link><contentLength>${r.size}</contentLength><pubDate>${r.published.toISOString().slice(0, 19)}</pubDate></torrent>\n` : ""}<enclosure url="${torrentUrl(r)}" length="${r.size}" type="application/x-bittorrent"/>
</item>`);
  return `<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0"><channel><title>${xml(channelTitle)}</title><link>${base}</link><description>${xml(channelTitle)}</description>
${items.join("\n")}
</channel></rss>`;
}

const bgmSubject = (s) => ({
  id: Number(s.id), type: 2, name: s.name, name_cn: s.nameCn, summary: "Made-up subject.",
  date: "2026-10-05", platform: "TV", eps: s.totalEpisodes, total_episodes: s.totalEpisodes,
  // As at Bangumi: a module may only be shown pictures from sites it declares. ani-rss can't reach it here and keeps its own.
  images: Object.fromEntries(["large", "common", "medium", "small", "grid"].map((k) => [k, `https://lain.bgm.tv/pic/cover/${s.id}.png`])),
  rating: { rank: 1, total: 100, score: 7.5, count: {} }, tags: [], infobox: [],
});
const bgmEpisodes = (s) => ({
  total: s.totalEpisodes,
  data: Array.from({ length: s.totalEpisodes }, (_, i) => ({
    id: Number(s.id) * 100 + i + 1, subject_id: Number(s.id), type: 0, ep: i + 1, sort: s.numbered + i + 1,
    name: `第${s.numbered + i + 1}話`, name_cn: `第${s.numbered + i + 1}话`, airdate: "2026-10-05",
  })),
});

const tmdbShow = (s) => ({
  id: s.tmdbId, name: s.nameCn, original_name: s.name, title: s.nameCn, original_title: s.name,
  first_air_date: "2026-10-05", release_date: "2026-10-05", overview: "Made-up show.", genre_ids: [16],
  genres: [{ id: 16, name: "动画" }], popularity: 1, vote_average: 7.5, vote_count: 10, origin_country: ["JP"],
  seasons: [{ id: s.tmdbId * 10, season_number: s.season, episode_count: s.totalEpisodes, name: "第 1 季", air_date: "2026-10-05" }],
  translations: { translations: [] }, credits: { cast: [] },
});
const bare = (name) => name.replace(/ (第.+|S\d+)$/, "");
const findShow = (text) => [...shows.values()].filter((s) => [s.name, s.nameCn, s.romaji].some((n) => text.includes(bare(n))));
const findTmdb = (id) => [...shows.values()].find((s) => String(s.tmdbId) === id);

// Host names are not routed on: configured hosts and proxied fixed hosts use distinct paths.
function answer(url) {
  const p = decodeURIComponent(url.pathname);
  const q = url.searchParams;
  let m;

  // Bangumi (api.bgm.tv), and the ani-rss cache of it (cache.wushuo.top/bgm/subjects/ID)
  if ((m = p.match(/^(?:\/v0|\/bgm)\/subjects\/(\d+)$/))) return shows.has(m[1]) && bgmSubject(shows.get(m[1]));
  if (p === "/v0/episodes") return shows.has(q.get("subject_id")) && bgmEpisodes(shows.get(q.get("subject_id")));
  if ((m = p.match(/^\/search\/subject\/(.+)$/))) {
    const list = findShow(m[1]).map(bgmSubject);
    return { results: list.length, list };
  }

  // TMDB (api.themoviedb.org)
  if (/^\/3\/search\/(tv|movie)$/.test(p)) {
    const results = p.endsWith("tv") ? findShow(q.get("query") ?? "").map(tmdbShow) : [];
    return { page: 1, total_pages: 1, total_results: results.length, results };
  }
  if ((m = p.match(/^\/3\/tv\/(\d+)(\/.*)?$/))) {
    const show = findTmdb(m[1]);
    if (!show) return false;
    if (!m[2]) return tmdbShow(show);
    if (m[2] === "/alternative_titles") return { id: show.tmdbId, results: [{ iso_3166_1: "JP", title: show.romaji, type: "romaji" }] };
    if (m[2] === "/episode_groups") return { id: show.tmdbId, results: [] };
    if (/^\/season\/\d+$/.test(m[2])) {
      return {
        season_number: 1,
        episodes: Array.from({ length: show.totalEpisodes }, (_, i) => ({ id: i + 1, episode_number: i + 1, season_number: 1, name: `第${i + 1}话` })),
      };
    }
    return false;
  }

  // AniBT (anibt.net)
  if (p === "/api/anime/groups") {
    const show = shows.get(q.get("bgmId"));
    const list = !show?.episodes.length ? [] : groups.map((g) => {
      const items = releasesOf(show.id, g.slug);
      return {
        groupId: `org_${g.id}`, slug: g.slug, name: g.name, status: "active",
        lastUpdatedAt: items[0]?.published.getTime() ?? 0,
        items: items.map((r) => ({
          episodeKey: pad(r.episode), language: ["chs"], resolution: "1080p", releaseId: r.hash,
          title: r.title, magnet: magnet(r), size: r.size, publishedAt: r.published.getTime(),
        })),
      };
    });
    return { data: { groups: list } };
  }
  if (p === "/api/seasons/anime") {
    const animes = [...shows.values()].filter((s) => !q.get("bgmId") || s.id === q.get("bgmId")).map((s) => ({
      animeId: s.id, bgmId: s.id, cover: `${base}/cover.png`, rating: 7.5, format: "TV",
      title: { chinese: s.nameCn, primary: s.nameCn, romaji: s.romaji }, rssReleaseCount: s.episodes.length,
    }));
    return { data: { currentSeason: "2026-10", requestedSeason: "2026-10", availableSeasons: ["2026-10"], byWeekday: [{ weekday: 1, weekdayLabel: "星期一", animes }] } };
  }
  if (p === "/rss/anime.xml") return { xml: rss("AniBT", releasesOf(q.get("bgmId"), q.get("groupSlug"))) };

  // AnimeGarden (api.animes.garden)
  if (p === "/subjects") {
    return { subjects: [...shows.values()].map((s) => ({ id: Number(s.id), name: s.nameCn, keywords: [s.nameCn], activedAt: "2026-10-05T00:00:00.000Z", isArchived: false })) };
  }
  if (p === "/resources") {
    const resources = releasesOf(q.get("subject")).map((r) => {
      const g = groups.find((x) => x.slug === r.group);
      return {
        id: r.episode, provider: "dmhy", providerId: r.hash, title: r.title, href: `${base}/episode/${r.hash}`,
        type: "动画", magnet: magnet(r), size: r.size, createdAt: r.published.toISOString(),
        fetchedAt: r.published.toISOString(), subjectId: Number(r.subject), fansub: { id: g.id, name: g.name },
      };
    });
    return { resources };
  }
  if (p === "/feed.xml") {
    const g = groups.find((x) => x.name === q.get("fansub"));
    const list = releasesOf(q.get("subject"), g?.slug).filter(() => !q.has("fansub") || g);
    return { xml: rss("Anime Garden", list) };
  }

  // Mikan (mikanhost): feed only, bangumiId is the Bangumi subject, subgroupid the group id above.
  if (p === "/RSS/Bangumi") {
    const g = groups.find((x) => x.id === q.get("subgroupid"));
    return { xml: rss(`Mikan Project - ${shows.get(q.get("bangumiId"))?.nameCn}`, releasesOf(q.get("bangumiId"), g?.slug), true) };
  }

  // Mikan's pages: a search that finds nothing.
  if (p === "/" || p === "/Home/Search") return { html: "<!DOCTYPE html><html><body><div id=\"sk-container\"></div></body></html>" };

  // ani-rss cache service (cache.wushuo.top)
  if (/^\/(bgm\/score|mikan\/bgm)\//.test(p)) return {};
  return false;
}

// ---------- HTTP ----------
const cover = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==", "base64");
const requests = []; // last requests, for checks
function note(entry) {
  requests.push(entry);
  if (requests.length > 500) requests.shift();
}

function send(res, status, type, body) {
  res.writeHead(status, { "content-type": type, "content-length": body.length });
  res.end(body);
}
const json = (res, value, status = 200) => send(res, status, "application/json; charset=utf-8", Buffer.from(JSON.stringify(value)));

// Throttled with a shared budget, refilled per 100 ms tick.
let budget = 0;
let budgetAt = 0;
// The share of each video that is sent; requests for the rest wait, so a check can act on an unfinished download.
let hold = 1;
const waiting = new Set(); // info hashes with a request waiting there
// `fault`: "stall" goes quiet after the first bytes, "drop" cuts the first connection halfway, "bad" flips one byte.
const dropped = new Set();
function sendFile(req, res, release, fault, name) {
  let start = 0, end = release.size - 1;
  const range = req.headers.range?.match(/^bytes=(\d*)-(\d*)$/);
  if (range) {
    if (range[1]) {
      start = Number(range[1]);
      if (range[2]) end = Math.min(end, Number(range[2]));
    } else start = Math.max(0, release.size - Number(range[2]));
  }
  // A video range is answered in small parts, as a server may: the downloader writes only what a whole response
  // brought, and asks for the rest next. Else it takes a whole video in one request and has no progress in between.
  if (range && release.hash) end = Math.min(end, start + PIECE - 1);
  if (start > end) return send(res, 416, "text/plain", Buffer.from("range"));
  const headers = { "content-type": "application/octet-stream", "content-length": end - start + 1, "accept-ranges": "bytes" };
  if (range) headers["content-range"] = `bytes ${start}-${end}/${release.size}`;
  res.writeHead(range ? 206 : 200, headers);
  if (req.method === "HEAD") return res.end();

  const fd = fs.openSync(release.file, "r");
  const flipped = fault === "bad" ? release.size >> 1 : -1;
  let cut = Infinity;
  if (fault === "drop" && !dropped.has(name)) {
    dropped.add(name);
    cut = start + Math.ceil((end - start) / 2);
  }
  let at = start, timer;
  const stop = () => clearTimeout(timer);
  res.on("close", () => {
    stop();
    fs.closeSync(fd);
  });
  const pump = () => {
    if (res.destroyed) return;
    // Only videos of a torrent are held, never the programs under /dl/.
    const limit = release.hash ? Math.floor(release.size * hold) : release.size;
    if (hold < 1 && release.hash && at >= limit) {
      waiting.add(release.hash);
      timer = setTimeout(pump, 100);
      return;
    }
    let n = Math.min(65536, end - at + 1, limit - at);
    if (rate > 0) {
      const now = Date.now();
      if (now - budgetAt >= 100) {
        budget = Math.ceil(rate / 10);
        budgetAt = now;
      }
      n = Math.min(n, budget);
      if (n === 0) {
        timer = setTimeout(pump, 100 - (now - budgetAt));
        return;
      }
      budget -= n;
    }
    const buffer = Buffer.allocUnsafe(n);
    fs.readSync(fd, buffer, 0, n, at);
    if (flipped >= at && flipped < at + n) buffer[flipped - at] ^= 1;
    at += n;
    if (fault === "stall") return res.write(buffer);
    if (at >= cut) return res.write(buffer, () => res.destroy());
    if (at > end) return res.end(buffer);
    if (res.write(buffer)) setImmediate(pump);
    else res.once("drain", pump);
  };
  pump();
}

// Control (direct requests only):
//   GET  /control/state                    shows, releases (hash, name, size, sha256), rate
//   GET  /control/requests                 last 500 requests, proxied ones with their host
//   POST /control/rate?bytes=N             0 = unlimited
//   POST /control/episode?subject=ID       publish the next episode of a show
//   POST /control/hold?share=S             send only this share of each video, 1 = all
//   GET  /control/hold                     which of them have a request waiting there
function control(req, res, url) {
  if (url.pathname === "/control/requests") return json(res, requests);
  if (url.pathname === "/control/rate" && req.method === "POST") {
    const bytes = Number(url.searchParams.get("bytes"));
    if (!(bytes >= 0)) return json(res, { error: "bytes" }, 400);
    rate = bytes;
    return json(res, { rate });
  }
  if (url.pathname === "/control/hold") {
    if (req.method !== "POST") return json(res, { waiting: [...waiting] });
    const share = Number(url.searchParams.get("share"));
    if (!(share >= 0 && share <= 1)) return json(res, { error: "share" }, 400);
    hold = share;
    waiting.clear();
    return json(res, { hold });
  }
  if (url.pathname === "/control/episode" && req.method === "POST") {
    const show = shows.get(url.searchParams.get("subject"));
    if (!show) return json(res, { error: "subject" }, 404);
    return json(res, addEpisode(show).map(describe));
  }
  if (url.pathname === "/control/state") {
    return json(res, {
      video, rate,
      shows: [...shows.values()].map((s) => ({ id: s.id, name: s.nameCn, releases: s.episodes.flat().map(describe) })),
    });
  }
  return json(res, { error: "unknown" }, 404);
}
const describe = ({ torrent, published, ...rest }) => ({ ...rest, published: published.toISOString() });

function handle(req, res, scheme) {
  // Proxy-form requests carry an absolute URL; TLS-intercepted ones only the Host header.
  const url = new URL(req.url, `${scheme}://${req.headers.host}`);
  const proxied = url.hostname !== "127.0.0.1";
  const entry = { method: req.method, host: proxied ? url.host : "", scheme, path: url.pathname + url.search, range: req.headers.range };
  if (!url.pathname.startsWith("/control/")) note(entry);
  res.on("finish", () => (entry.status = res.statusCode));
  req.resume();
  if (!proxied && url.pathname.startsWith("/control/")) return control(req, res, url);
  let m;
  if ((m = url.pathname.match(/^\/torrents\/([0-9a-f]{40})\.torrent$/)) && releases.has(m[1])) {
    return send(res, 200, "application/x-bittorrent", releases.get(m[1]).torrent);
  }
  if (url.pathname.startsWith("/files/")) {
    const release = files.get(decodeURIComponent(url.pathname.slice(7)));
    if (release) return sendFile(req, res, release);
  }
  if ((m = url.pathname.match(/^\/dl\/(ok|stall|drop|bad)\/(jre\.tar\.gz|ani-rss\.jar)$/)) && opt.cache) {
    const file = path.join(opt.cache, m[2]);
    return sendFile(req, res, { file, size: fs.statSync(file).size }, m[1], m[2]);
  }
  if (url.pathname === "/cover.png") return send(res, 200, "image/png", cover);
  const body = answer(url);
  if (!body) return json(res, { code: 404, message: "not in fixture" }, 404);
  if (body.html) return send(res, 200, "text/html; charset=utf-8", Buffer.from(body.html));
  if (body.xml) return send(res, 200, "application/xml; charset=utf-8", Buffer.from(body.xml));
  return json(res, body);
}

const server = http.createServer((req, res) => handle(req, res, "http"));
const tls = opt["tls-cert"] &&
  https.createServer({ cert: fs.readFileSync(opt["tls-cert"]), key: fs.readFileSync(opt["tls-key"]) }, (req, res) => handle(req, res, "https"));
if (tls) tls.on("tlsClientError", (error) => note({ method: "TLS", error: error.message }));

// HTTPS through the proxy: terminate it here if a certificate was given, else refuse. Nothing is forwarded.
server.on("connect", (req, socket, head) => {
  note({ method: "CONNECT", host: req.url, status: tls ? 200 : 403 });
  socket.on("error", () => {});
  if (!tls) return socket.end("HTTP/1.1 403 Forbidden\r\n\r\n");
  socket.write("HTTP/1.1 200 Connection Established\r\n\r\n");
  if (head.length) socket.unshift(head);
  tls.emit("connection", socket);
});

function quit() {
  if (ownDir) fs.rmSync(dir, { recursive: true, force: true });
  process.exit(0);
}
process.on("SIGTERM", quit);
process.on("SIGINT", quit);

server.listen(Number(opt.port), "127.0.0.1", () => {
  base = `http://127.0.0.1:${server.address().port}`;
  for (const show of shows.values()) {
    if (show.special) addEpisode(show, true);
    for (let i = 0; i < (show.published ?? Number(opt.episodes)); i++) addEpisode(show);
  }
  console.log(JSON.stringify({ port: server.address().port, url: base, video }));
});
