// worker.js with a stand-in for the one module that only Cloudflare has. Rooms and hibernation need the real runtime.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { keysOf, networksOf, RELAY } from "./relay.js";

const module = (source) => `data:text/javascript,${encodeURIComponent(source)}`;
const base = module("export class DurableObject { constructor(ctx, env) { this.ctx = ctx; this.env = env; } }");
const { default: worker, RelayDesk } = await import(module(readFileSync(new URL("worker.js", import.meta.url), "utf8")
  .replace("cloudflare:workers", base)
  .replaceAll('from "./', `from "${new URL("./", import.meta.url)}`)));

const ENV = { TURN_KEY_ID: "key", TURN_KEY_API_TOKEN: "k1secret", ACCOUNT_ID: "0123456789abcdef".repeat(2), ANALYTICS_TOKEN: "analytics" };

test("only the worker says under which keys somebody is counted", async () => {
  const target = { room: "ab".repeat(16), token: "cd".repeat(16) };
  const passedOn = async (env, headers) => {
    let request;
    const room = {
      async fetch(it) {
        request = it;
        return new Response();
      },
    };
    await worker.fetch(new Request(`https://watch.example/v1/rooms/${target.room}?member=${target.token}`, {
      headers: { Upgrade: "websocket", ...headers },
    }), { ...env, ROOMS: { idFromName: (name) => name, get: () => room } });
    return request.headers.get("X-Relay-Keys");
  };
  const forged = { "X-Relay-Keys": "m:1,r:2,a:3" };
  const address = { "CF-Connecting-IP": "192.0.2.7" };
  const right = (await keysOf("k1secret", { ...target, networks: networksOf("192.0.2.7") })).join();
  assert.equal(await passedOn(ENV, address), right);
  assert.equal(await passedOn(ENV, { ...address, ...forged }), right);
  assert.equal(await passedOn(ENV, forged), null, "no address, no relay");
  assert.equal(await passedOn({}, { ...address, ...forged }), null, "not set up");
});

/** The desk's object with its storage, and Cloudflare's API behind `fetch`. */
function setUp(t) {
  const it = { kept: new Map(), due: null, noPut: false, noAlarms: 0, total: 0, revoked: [] };
  const storage = {
    kv: {
      get: (key) => structuredClone(it.kept.get(key)),
      put(key, value) {
        if (it.noPut) throw new Error("no more rows today");
        it.kept.set(key, structuredClone(value));
      },
    },
    async setAlarm(at) {
      if (it.noAlarms-- > 0) throw new Error("no more rows today");
      it.due = at;
    },
    async deleteAll() {
      it.kept.clear();
      it.due = null;
    },
  };
  t.mock.method(globalThis, "fetch", async (url) => {
    if (url.endsWith("/graphql")) {
      const month = [{ sum: { egressBytes: it.total } }];
      return Response.json({ data: { viewer: { accounts: [{ month, day: [], users: [] }] } }, errors: null });
    }
    if (url.endsWith("/revoke")) {
      it.revoked.push(url.split("/").at(-2));
      return new Response(null, { status: 204 });
    }
    return Response.json({ iceServers: [{ urls: ["turn:a.example"], username: "u", credential: "c" }] }, { status: 201 });
  });
  it.wake = (env = ENV) => new RelayDesk({ storage }, env);
  return it;
}

test("the alarm reaches the desk, in a new object too", async (t) => {
  const it = setUp(t);
  assert.equal((await it.wake().issue(["m:1", "r:1", "a:1"])).username, "u");
  assert.ok(Math.abs(it.due - Date.now() - RELAY.check) < 5000);
  it.total = 800e9;
  await it.wake().alarm();
  assert.deepEqual(it.revoked, ["u"]);
});

test("the alarm revokes and comes back when storage fails", async (t) => {
  for (const broken of [{ noPut: true }, { noAlarms: 1 }, { noPut: true, noAlarms: 1 }]) {
    const it = setUp(t);
    await it.wake().issue(["m:1", "r:1", "a:1"]);
    Object.assign(it, broken, { total: 800e9, due: null });
    await it.wake().alarm();
    assert.deepEqual([...new Set(it.revoked)], ["u"], JSON.stringify(broken));
    assert.ok(it.due > Date.now(), JSON.stringify(broken));
    t.mock.restoreAll();
  }
  const it = setUp(t);
  await it.wake().issue(["m:1", "r:1", "a:1"]);
  it.noAlarms = Infinity;
  await assert.rejects(it.wake().alarm(), "the runtime repeats an alarm that throws");
  assert.deepEqual(it.revoked, ["u"], "nobody will look again, so nothing goes on");
});

test("without the secrets the desk answers no and deletes what it has", async (t) => {
  const it = setUp(t);
  await it.wake().issue(["m:1", "r:1", "a:1"]);
  assert.equal(it.kept.size, 1);
  const desk = it.wake({});
  assert.equal(await desk.issue(["m:1", "r:1", "a:1"]), null);
  await desk.alarm();
  assert.equal(it.kept.size, 0);
});
