// Offline conformance check. Runs the exact plugin shipped with the Mac app, no dependencies.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { runInNewContext } from "node:vm";

const script = await readFile(new URL("../Resources/Plugins/aniskip.arohaplugin/main.js", import.meta.url), "utf8");
const queries = [];
let mappings = "";
let provider;
let status = 200;
const results = [
  { skipType: "op", episodeLength: 1440, interval: { startTime: 4, endTime: 94 } },
  { skipType: "ed", episodeLength: 1441, interval: { startTime: 1300, endTime: 1390 } }
];
const host = {
  markers: { provide(fn) { provider = fn; } },
  settings: { get() { return mappings; } },
  async fetch(url) {
    queries.push(url);
    return { status, text: JSON.stringify({ found: true, results }) };
  }
};
runInNewContext(script, { aroha: host });
const item = { kind: "episode", episode: 3, season: 2, seriesTitle: "Example" };
const query = async (missing = ["intro", "credits"], duration = 1440) =>
  JSON.parse(JSON.stringify(await provider({ item, duration, missing })));
assert.deepEqual(await query(), []);
mappings = "Example#1=11";
assert.deepEqual(await query(), []);
item.providerIds = { mal: "20" };
assert.deepEqual(await query([]), []);
assert.equal(queries.length, 0);
assert.deepEqual(await query(["credits"]), [{ kind: "credits", start: 1300, end: 1390 }]);
assert.equal(queries.pop(), "https://api.aniskip.com/v2/skip-times/20/3?types=ed&episodeLength=0");
assert.deepEqual(await query(undefined, 1450), []);
item.seasonProviderIds = { MyAnimeList: "22" };
assert.equal((await query()).length, 2);
assert.match(queries.pop(), /times\/22\/3\?/);
mappings += "；Example#2=33";
assert.equal((await query()).length, 2);
assert.match(queries.pop(), /times\/33\/3\?/);
results[0].interval.endTime = 2222;
results[1].episodeLength = 1420;
assert.deepEqual(await query(), []);
status = 404;
assert.deepEqual(await query(), []);
console.log("PASS AniSkip script (Node)");
