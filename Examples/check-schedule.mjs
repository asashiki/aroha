// What Tools/build-schedule.mjs publishes when something goes wrong. Offline: the real script runs in a child
// whose fetch is replaced.
//
//   node Examples/check-schedule.mjs
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const script = fileURLToPath(new URL("../Tools/build-schedule.mjs", import.meta.url));
const address = "https://aroha.invalid/data/schedule.json";

// Runs before the script. CASE says what the published address answers and how Bangumi behaves.
const hook = `
import fs from "node:fs";
import { syncBuiltinESMExports } from "node:module";
const { published, bangumi = "down", cutWrite } = JSON.parse(process.env.CASE);
const kill = () => process.kill(process.pid, "SIGKILL");
globalThis.setTimeout = (done) => setImmediate(done); // no retry waits
globalThis.fetch = async (url) => {
  if (url === ${JSON.stringify(address)}) {
    if (published === undefined) throw new Error("unreachable");
    return new Response(published, { status: published === null ? 404 : 200 });
  }
  console.log("asked Bangumi");
  if (bangumi === "killed") kill();
  if (bangumi === "down") return new Response("", { status: 502 });
  const ids = Array.from({ length: 30 }, (_, n) => n + 1);
  if (url.endsWith("/calendar")) return Response.json([{ items: ids.map((id) => ({ id, type: 2, air_weekday: 1 })) }]);
  if (url.endsWith("data.json")) return Response.json({ items: [] });
  if (url.includes("/episodes")) return Response.json({ data: [], total: 0 });
  return Response.json({ name: "made up", date: "2020-01-01" });
};
if (cutWrite) {
  fs.promises.writeFile = async (path, text) => {
    fs.writeFileSync(path, text.slice(0, text.length / 2));
    kill();
  };
  syncBuiltinESMExports();
}`;

const hours = (n) => new Date(Date.now() - n * 3600000).toISOString();
// Two shows as the builder really wrote them.
const shows = [{ id: 899, title: "名侦探柯南", image: "https://lain.bgm.tv/r/400/pic/cover/l/01/88/899_REwVW.jpg", region: "ja", watchers: 11131,
  airings: [{ at: "2026-12-26T09:00Z", episode: 1225 }, { at: "2027-01-02T09:00Z" }] },
{ id: 390200, title: "列女战纪：女娲石记", image: "https://lain.bgm.tv/r/400/pic/cover/l/1c/b4/390200_Z9jPp.jpg", region: "zh", watchers: 7,
  airings: [{ date: "2026-12-21" }, { date: "2026-12-28" }, { date: "2027-01-04" }] }];
const schedule = (age, schema = 1) => JSON.stringify({ schema, updated: hours(age), source: "Bangumi, bangumi-data (CC BY 4.0)", shows });
const root = await mkdtemp(join(tmpdir(), "check-schedule-"));
let count = 0;

/** `copy` is what the workflow's curl step left at the output path. */
async function run(options, copy) {
  const out = join(root, String(count++), "data", "schedule.json");
  if (copy !== undefined) {
    await mkdir(dirname(out), { recursive: true });
    await writeFile(out, copy);
  }
  const child = await new Promise((done) => execFile(process.execPath,
    ["--import", `data:text/javascript,${encodeURIComponent(hook)}`, script, out, address],
    { env: { ...process.env, CASE: JSON.stringify(options) }, timeout: 10000 },
    (error, stdout) => done({ code: error ? error.code ?? error.signal : 0, stdout })));
  return { ...child, file: await readFile(out, "utf8").catch(() => null) };
}

const fresh = schedule(19), recent = schedule(7 * 24), old = schedule(9 * 24), foreign = schedule(1, 2), html = "<html>oops</html>";

try {
  await Promise.all(Object.entries({
    async "younger than 20 hours is kept without asking Bangumi"() {
      const r = await run({ published: fresh }, fresh);
      assert.deepEqual([r.code, r.file, r.stdout], [0, fresh, ""]);
    },
    async "up to 8 days old is kept when Bangumi is down"() {
      for (const copy of [recent, undefined]) {
        const r = await run({ published: recent }, copy);
        assert.deepEqual([r.code, r.file], [0, recent]);
        assert.match(r.stdout, /::warning::kept the schedule/);
      }
    },
    async "older fails the step but stays, also when the copy step failed"() {
      for (const copy of [old, undefined]) {
        const r = await run({ published: old }, copy);
        assert.deepEqual([r.code, r.file], [1, old]);
      }
    },
    async "unreachable or not JSON leaves the copy alone"() {
      for (const published of [undefined, html]) {
        const r = await run({ published }, recent);
        assert.deepEqual([r.code, r.file], [1, recent]);
      }
    },
    async "nothing usable publishes nothing"() {
      for (const published of [undefined, null, html]) {
        const r = await run({ published });
        assert.deepEqual([r.code, r.file], [1, null]);
      }
    },
    async "another schema stays"() {
      const r = await run({ published: foreign });
      assert.deepEqual([r.code, r.file], [1, foreign]);
    },
    async "a run killed while reading Bangumi leaves the published file"() {
      const r = await run({ published: old, bangumi: "killed" });
      assert.deepEqual([r.code, r.file], ["SIGKILL", old]);
    },
    async "a run killed while writing leaves the whole old file"() {
      const r = await run({ published: fresh, cutWrite: true }, recent);
      assert.deepEqual([r.code, r.file], ["SIGKILL", recent]);
    },
    async "a finished build replaces the old file"() {
      const r = await run({ published: old, bangumi: "up" }, old);
      assert.equal(r.code, 0);
      assert.equal(JSON.parse(r.file).shows.length, 30);
    },
  }).map(([name, check]) => check().catch((error) => {
    error.message = `${name}: ${error.message}`;
    throw error;
  })));
} finally {
  await rm(root, { recursive: true, force: true });
}
console.log("PASS schedule fallback");
