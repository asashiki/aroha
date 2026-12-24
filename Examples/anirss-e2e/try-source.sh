#!/bin/bash
# Real ani-rss + transmission-daemon downloading from source.mjs, everything on 127.0.0.1.
# The downloader is always the one in this checkout's Resources/transmission, as in run.sh.
# Overridable inputs: SETUP, CACHE (ani-rss.jar, jre.tar.gz), WORK.
set -euo pipefail

SETUP=${SETUP:-/tmp/aroha-anirss/setup.sh}
CACHE=${CACHE:-/tmp/aroha-anirss-run/cache}
WORK=${WORK:-/tmp/aroha-anirss-run/e2e/try-source-$(date +%Y%m%d-%H%M%S)}
HERE=$(cd "$(dirname "$0")" && pwd -P)
DAEMON_ARCHIVE=$(cd "$HERE/../.." && pwd -P)/Resources/transmission/transmission-daemon-4.1.5-macos-arm64.tar.gz

say() { printf '[try %3ds] %s\n' "$SECONDS" "$*"; }
die() { printf '[try] FAIL: %s\n' "$*" >&2; exit 1; }

[ ! -e "$WORK" ] || { echo "[try] $WORK is already there" >&2; exit 1; }
mkdir -p "$WORK/root/dl" "$WORK/root/config"
WORK=$(cd "$WORK" && pwd -P)
ROOT=$WORK/root
ln -s "$CACHE/jre.tar.gz" "$ROOT/dl/jre.tar.gz"
ln -s "$CACHE/ani-rss.jar" "$ROOT/dl/ani-rss.jar"

# Three free ports for ani-rss, transmission RPC and the BitTorrent peer socket.
read -r ANIRSS_PORT ANIRSS_RPC_PORT ANIRSS_PEER_PORT < <(node -e '
  const net = require("node:net");
  const all = [0, 1, 2].map(() => new Promise((ok) => { const s = net.createServer().listen(0, "127.0.0.1", () => ok(s)); }));
  Promise.all(all).then((list) => { console.log(list.map((s) => s.address().port).join(" ")); list.forEach((s) => s.close()); });
')
export ANIRSS_ROOT=$ROOT ANIRSS_PORT ANIRSS_RPC_PORT ANIRSS_PEER_PORT ANIRSS_PEER_BIND=127.0.0.1
export ANIRSS_DAEMON_ARCHIVE=$DAEMON_ARCHIVE

FIXTURE_PID=
cleanup() {
  local status=$?
  bash "$SETUP" stop >/dev/null || status=1
  if [ -n "$FIXTURE_PID" ]; then
    kill "$FIXTURE_PID" 2>/dev/null || true
    wait "$FIXTURE_PID" 2>/dev/null || true
  fi
  local port left
  for port in "$ANIRSS_PORT" "$ANIRSS_RPC_PORT" "$ANIRSS_PEER_PORT" ${FIXTURE_PORT:-}; do
    if lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then echo "[try] port $port still listening" >&2; status=1; fi
  done
  left=$(ps -axww -o pid=,command= | awk -v dir="$WORK/" 'index($0, dir) && !/awk/' || true)
  if [ -n "$left" ]; then echo "[try] processes left: $left" >&2; status=1; fi
  if [ "$status" = 0 ]; then say "PASS: stopped, no process or port left"; else echo "[try] FAIL (logs in $WORK)" >&2; fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

# Throwaway certificate for the fixed https hosts; only this Java install trusts it.
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=anirss-fixture \
  -addext "subjectAltName=DNS:cache.wushuo.top,DNS:bgm.tv,DNS:api.github.com,DNS:graphql.anilist.co" \
  -keyout "$WORK/tls.key" -out "$WORK/tls.crt" 2>/dev/null || die "openssl"

node "$HERE/source.mjs" --dir "$WORK/media" --tls-cert "$WORK/tls.crt" --tls-key "$WORK/tls.key" \
  >"$WORK/fixture.json" 2>"$WORK/fixture.log" &
FIXTURE_PID=$!
until [ -s "$WORK/fixture.json" ]; do
  kill -0 "$FIXTURE_PID" 2>/dev/null || die "fixture died: $(<"$WORK/fixture.log")"
  sleep 0.2
done
FIXTURE_PORT=$(node -p 'JSON.parse(require("node:fs").readFileSync(process.argv[1])).port' "$WORK/fixture.json")
FIXTURE=http://127.0.0.1:$FIXTURE_PORT
say "fixture $(<"$WORK/fixture.json")"

# First pass installs, checks and stops; it writes config.v2.json, which is then redirected.
bash "$SETUP" >"$WORK/setup.log" 2>&1 || die "setup.sh: $(<"$WORK/setup.log")"
say "installed and checked"

JHOME=$ROOT/jre/Contents/Home
# jssecacerts replaces cacerts when present: no JVM flag needed, and no real https host is trusted.
"$JHOME/bin/keytool" -J-XX:-UsePerfData -importcert -noprompt -alias fixture -file "$WORK/tls.crt" \
  -keystore "$JHOME/lib/security/jssecacerts" -storepass changeit >/dev/null 2>&1 || die "keytool"

# Spring reads config/application.yaml from the working directory, which setup.sh sets to ROOT.
cat >"$ROOT/config/application.yaml" <<EOF
ani-rss:
  sources:
    mikan: { host: "$FIXTURE" }
    anibt: { host: "$FIXTURE" }
    anime-garden: { api-host: "$FIXTURE", web-host: "$FIXTURE", bgm-host: "$FIXTURE" }
EOF

CFG=$ROOT/ani-rss/config.v2.json
set_cfg() { plutil -replace "$1" "$2" "$3" "$CFG" || die "config $1"; }
set_cfg bgmApi -string "$FIXTURE"
set_cfg tmdbApi -string "$FIXTURE"
set_cfg mikanHost -string "$FIXTURE"
# ani-rss's own proxy, for every public host name: fixed hosts reach the fixture, nothing leaves the Mac.
set_cfg proxy -bool true
set_cfg proxyType -string HTTP
set_cfg proxyHost -string 127.0.0.1
set_cfg proxyPort -integer "$FIXTURE_PORT"
set_cfg proxyList -string "$(printf '%s\n' com org net me top tv co io app garden moe info day rip si in)"

bash "$SETUP" start >>"$WORK/setup.log" 2>&1 || die "setup.sh start: $(<"$WORK/setup.log")"
say "ani-rss on $ANIRSS_PORT, daemon on $ANIRSS_RPC_PORT"

FIXTURE=$FIXTURE API=http://127.0.0.1:$ANIRSS_PORT/api ROOT=$ROOT node --input-type=module - <<'EOF'
import { createHash } from "node:crypto";
import fs from "node:fs";
import path from "node:path";

const { FIXTURE, API, ROOT } = process.env;
const key = fs.readFileSync(`${ROOT}/api-key`, "utf8").trim();
const say = (text) => console.log(`[flow] ${text}`);
const check = (ok, text) => {
  if (!ok) throw new Error(text);
};
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function api(name, body) {
  const response = await fetch(`${API}/${name}`, {
    method: "POST",
    headers: { "api-key": key, "content-type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
    signal: AbortSignal.timeout(90000),
  });
  const result = await response.json();
  check(result.code === 200, `${name}: ${result.code} ${result.message}`);
  return result.data;
}
const fixture = async (name, method = "GET") => (await fetch(`${FIXTURE}/control/${name}`, { method })).json();

const subject = "900001";
const bgmUrl = `https://bgm.tv/subject/${subject}`;
async function subscribeForm(source, type) {
  const groups = await api("rssSource/groups", { source, id: subject });
  const group = groups.find((g) => g.name === "LoliHouse");
  check(group, `${source} groups: ${JSON.stringify(groups.map((g) => g.name))}`);
  const ani = await api("rssToAni", { url: group.rss, type, bgmUrl, subgroup: group.name, enable: false });
  const preview = await api("previewAni", ani);
  check(preview.items.map((i) => i.episode).join() === "1,2", `${source} preview: ${JSON.stringify(preview.items.map((i) => i.title))}`);
  say(`${source}: ${groups.length} groups, title "${ani.title}", season ${ani.season}, total ${ani.totalEpisodeNumber}, preview episodes 1,2`);
  return ani;
}

// The other two feed types, and the season lists of the two sources.
for (const [type, url] of [["mikan", `${FIXTURE}/RSS/Bangumi?bangumiId=${subject}&subgroupid=501`], ["other", `${FIXTURE}/feed.xml?subject=${subject}&fansub=LoliHouse`]]) {
  const form = await api("rssToAni", { url, type, bgmUrl, subgroup: "LoliHouse", enable: false });
  const preview = await api("previewAni", form);
  check(preview.items.map((i) => i.episode).join() === "1,2", `${type} preview: ${JSON.stringify(preview.items.map((i) => i.title))}`);
  say(`${type} feed: preview episodes 1,2`);
}
for (const source of ["anibt", "ag"]) {
  const catalog = await api("rssSource/list", { source });
  check(catalog.totalItem >= 2, `${source} list: ${JSON.stringify(catalog)}`);
  say(`${source} season list: ${catalog.totalItem} shows`);
}

await fixture("rate?bytes=1500000", "POST");
await subscribeForm("ag", "anime-garden");
const ani = await subscribeForm("anibt", "ani-bt");
await api("addAni?override=false", ani);
await api("batchEnable?value=true", [ani.id]);

function* walk(dir) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) yield* walk(full);
    else yield full;
  }
}
const sha256 = (file) => createHash("sha256").update(fs.readFileSync(file)).digest("hex");
const releases = async () => (await fixture("state")).shows.find((s) => s.id === subject).releases.filter((r) => r.group === "lolihouse");

// Wait for the listed episodes; return the progress values seen strictly between 0 and 100.
async function download(episodes) {
  const wanted = (await releases()).filter((r) => episodes.includes(r.episode));
  // Refused while ani-rss is still busy with the previous refresh or rename.
  for (let tries = 0; ; tries++) {
    try {
      await api("refreshAni", { id: ani.id });
      break;
    } catch (error) {
      if (tries >= 100 || !error.message.includes("存在未完成任务")) throw error;
      await sleep(500);
    }
  }
  const seen = new Set();
  const deadline = Date.now() + 120000;
  for (;;) {
    const torrents = await api("torrentsInfos");
    for (const t of torrents) if (t.progress > 0 && t.progress < 100) seen.add(t.progress);
    const done = wanted.every((r) => torrents.some((t) => t.hash === r.hash && t.progress === 100));
    if (done) {
      const found = [...walk(`${ROOT}/downloads`)].map((file) => ({ file, sum: sha256(file) }));
      for (const r of wanted) {
        const match = found.find((f) => f.sum === r.sha256);
        check(match, `episode ${r.episode}: no file with the served checksum; files: ${found.map((f) => f.file)}`);
        say(`episode ${r.episode}: ${r.size} bytes, sha256 ${r.sha256.slice(0, 16)} equal, ${path.relative(ROOT, match.file)}`);
      }
      return [...seen];
    }
    check(Date.now() < deadline, `timeout, torrents: ${JSON.stringify(torrents.map((t) => [t.name, t.state, t.progress]))}`);
    await sleep(200);
  }
}

const seen = await download([1, 2]);
check(seen.length > 0, "no progress between 0 and 100 seen");
say(`progress seen: ${seen.sort((a, b) => a - b).join(" ")}`);

await fixture(`episode?subject=${subject}`, "POST");
const later = await download([3]);
say(`added episode 3 downloaded, progress seen: ${later.sort((a, b) => a - b).join(" ")}`);

const requests = await fixture("requests");
const count = (list) => Object.entries(list.reduce((m, k) => ((m[k] = (m[k] ?? 0) + 1), m), {})).map(([k, n]) => `${k} x${n}`).join(", ");
say(`CONNECT: ${count(requests.filter((r) => r.method === "CONNECT").map((r) => r.host)) || "none"}`);
say(`https answered: ${count(requests.filter((r) => r.scheme === "https").map((r) => `${r.host}${r.path} ${r.status}`)) || "none"}`);
say(`TLS errors: ${count(requests.filter((r) => r.method === "TLS").map((r) => r.error)) || "none"}`);
say(`not in fixture: ${count(requests.filter((r) => r.status === 404).map((r) => `${r.host}${r.path}`)) || "none"}`);
// Configured hosts: ani-rss must have asked the fixture itself.
const direct = requests.filter((r) => !r.host && r.status === 200).map((r) => r.path.split("?")[0]);
const expected = ["/v0/subjects/900001", "/v0/episodes", "/3/search/tv", "/api/anime/groups", "/api/seasons/anime", "/resources", "/subjects", "/rss/anime.xml", "/feed.xml"];
for (const wanted of expected) check(direct.includes(wanted), `never asked: ${wanted}`);
say(`configured hosts asked: ${expected.join(" ")}`);
check(requests.some((r) => r.scheme === "https" && r.host === "cache.wushuo.top" && r.status === 200), "fixed https host never reached the fixture");
EOF
say "flow done"
