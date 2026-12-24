import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { randomBytes } from "node:crypto";
import { once } from "node:events";
import { connect } from "node:net";
import { PassThrough } from "node:stream";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { setFlagsFromString } from "node:v8";
import { runInNewContext } from "node:vm";
import { CLOSE, LIMITS } from "./room.js";
import { CAPS, createWatchServer } from "./serve.js";

const hex = () => randomBytes(16).toString("hex");
const send = (body, more) => JSON.stringify({ t: "send", body, ...more });
const clock = '{"t":"clock","c":1}';
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function eventually(what, holds) {
  for (const deadline = Date.now() + 2000; !holds(); await sleep(10)) assert.ok(Date.now() < deadline, what);
}

/** A server on a free port, with a clock the test can push forward. */
async function start(t, caps, env) {
  const defaults = { ...CAPS };
  Object.assign(CAPS, { linger: 50 }, caps);
  let skipped = 0;
  const { server, sweep, rooms } = createWatchServer(() => Date.now() + skipped, env);
  const sockets = new Set();
  server.on("connection", (socket) => sockets.add(socket));
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  t.after(() => {
    Object.assign(CAPS, defaults);
    for (const socket of sockets) socket.destroy();
    server.close();
  });
  const { port } = server.address();
  return { server, port, sweep, rooms, sockets, http: `http://127.0.0.1:${port}`, skip: (ms) => (skipped += ms) };
}

/** What comes in, one after the other. */
class Inbox {
  #items = [];
  #waiting = [];

  put(item) {
    const next = this.#waiting.shift();
    if (next) next(item);
    else this.#items.push(item);
  }

  async next() {
    if (this.#items.length) return this.#items.shift();
    let timer;
    const late = new Promise((_, reject) => (timer = setTimeout(reject, 5000, new Error("nothing arrived"))));
    return Promise.race([new Promise((resolve) => this.#waiting.push(resolve)), late]).finally(() => clearTimeout(timer));
  }

  async until(wanted) {
    for (;;) {
      const item = await this.next();
      if (wanted(item)) return item;
    }
  }
}

/** Node's own client. Its inbox ends with `{ code }`. */
class Peer extends Inbox {
  constructor({ port }, room, token = hex(), headers = {}) {
    super();
    this.ws = new WebSocket(`ws://127.0.0.1:${port}/v1/rooms/${room}?member=${token}`, { headers });
    this.ws.onmessage = ({ data }) => this.put(JSON.parse(data));
    this.ws.onclose = ({ code }) => this.put({ code });
  }
}

const frame = (opcode, payload, { fin = true, mask = true, reserved = 0, length = payload.length } = {}) => {
  const data = Buffer.from(payload);
  const head = [(fin ? 0x80 : 0) | reserved | opcode];
  const flag = mask ? 0x80 : 0;
  if (length < 126) head.push(flag | length);
  else if (length < 65_536) head.push(flag | 126, length >> 8, length & 255);
  else {
    const long = Buffer.alloc(8);
    long.writeBigUInt64BE(BigInt(length));
    head.push(flag | 127, ...long);
  }
  if (!mask) return Buffer.concat([Buffer.from(head), data]);
  const key = randomBytes(4);
  return Buffer.concat([Buffer.from(head), key, data.map((byte, i) => byte ^ key[i & 3])]);
};

/** A client that can misbehave. Its inbox holds `{ opcode, text, code }` and ends with "end". */
class Raw extends Inbox {
  #data = Buffer.alloc(0);
  #head = true;

  constructor({ port }, path, { first = Buffer.alloc(0), version = 13 } = {}) {
    super();
    this.socket = connect(port, "127.0.0.1");
    this.socket.on("data", (chunk) => this.#read(chunk));
    this.socket.on("error", () => {});
    this.socket.on("close", () => this.put("end"));
    this.socket.write(Buffer.concat([Buffer.from(`GET ${path} HTTP/1.1\r\nHost: x\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n`
      + `Sec-WebSocket-Version: ${version}\r\nSec-WebSocket-Key: ${randomBytes(16).toString("base64")}\r\n\r\n`), first]));
  }

  write(...frames) {
    this.socket.write(Buffer.concat(frames));
  }

  #read(chunk) {
    this.#data = Buffer.concat([this.#data, chunk]);
    if (this.#head) {
      const end = this.#data.indexOf("\r\n\r\n");
      if (end < 0) return;
      this.put(this.#data.toString("latin1", 9, 12));
      this.#data = this.#data.subarray(end + 4);
      this.#head = false;
    }
    while (this.#data.length >= 2) {
      const short = this.#data[1];
      const start = short === 126 ? 4 : 2;
      if (this.#data.length < start) return;
      const end = start + (short === 126 ? this.#data.readUInt16BE(2) : short);
      if (this.#data.length < end) return;
      const payload = this.#data.subarray(start, end);
      const opcode = this.#data[0] & 15;
      this.put({ opcode, text: payload.toString(), code: opcode === 8 ? payload.readUInt16BE() : undefined });
      this.#data = this.#data.subarray(end);
    }
  }
}

const path = (room = hex(), token = hex()) => `/v1/rooms/${room}?member=${token}`;

test("plain HTTP", async (t) => {
  const { http } = await start(t);
  const health = await fetch(`${http}/health`);
  assert.equal(health.status, 200);
  assert.deepEqual(await health.json(), { ok: true, v: 1 });
  assert.equal((await fetch(`${http}/`)).status, 404);
  assert.equal((await fetch(http + path())).status, 426);
});

test("bad paths, tokens and handshakes never reach a room", async (t) => {
  const server = await start(t);
  for (const bad of ["/", "/health", path("a"), path(hex(), "short"), `${path()}&x=1`, path(hex().toUpperCase().replace(/^./, "A"))]) {
    assert.equal(await new Raw(server, bad).next(), "404", bad);
  }
  assert.equal(await new Raw(server, path(), { version: 8 }).next(), "400");
  assert.equal(server.rooms.size, 0);
});

test("a room over real sockets", async (t) => {
  const server = await start(t);
  const [room, token] = [hex(), hex()];
  const a = new Peer(server, room);
  assert.deepEqual((await a.next()).seats, [1]);
  const b = new Peer(server, room, token);
  assert.equal((await b.next()).seat, 2);
  assert.deepEqual(await a.next(), { t: "join", seat: 2 });

  a.ws.send(send("state", { keep: true }));
  for (const peer of [a, b]) assert.equal((await peer.next()).body, "state");
  b.ws.send(send("whisper", { to: 1 }));
  assert.equal((await a.next()).body, "whisper");
  a.ws.send('{"t":"clock","c":3}');
  const { c, now } = await a.next();
  assert.equal(c, 3);
  assert.ok(Math.abs(now - Date.now()) < 1000);

  const again = new Peer(server, room, token);
  const welcome = await again.next();
  assert.deepEqual([welcome.seat, welcome.seats, welcome.last.body], [2, [1, 2], "state"]);
  assert.deepEqual(await b.next(), { code: CLOSE.replaced });
  assert.deepEqual(await a.next(), { t: "join", seat: 2 });

  const rest = [new Peer(server, room), new Peer(server, room)];
  for (const peer of rest) await peer.next();
  assert.deepEqual(await new Peer(server, room).next(), { code: CLOSE.full });

  rest[0].ws.send("nonsense");
  assert.deepEqual(await rest[0].until((x) => x.code), { code: CLOSE.malformed });
  for (let i = 0; i <= LIMITS.messages; i++) rest[1].ws.send('{"t":"clock","c":1}');
  assert.deepEqual(await rest[1].until((x) => x.code), { code: CLOSE.flood });
  again.ws.close();
  await a.until((x) => x.t === "leave" && x.seat === 2);
  assert.deepEqual(await again.until((x) => x.code), { code: 1000 });
});

test("a message in pieces, with a ping between them, byte by byte", async (t) => {
  const server = await start(t);
  const text = send("a".repeat(300), { x: "番剧" });
  const bytes = Buffer.from(text);
  const whole = Buffer.concat([
    frame(1, bytes.subarray(0, 200), { fin: false }), frame(9, "hi"), frame(0, "", { fin: false }),
    frame(0, bytes.subarray(200, 321), { fin: false }), frame(0, bytes.subarray(321)),
  ]);
  // The first part arrives together with the handshake.
  const raw = new Raw(server, path(), { first: whole.subarray(0, 50) });
  assert.equal(await raw.next(), "101");
  assert.equal(JSON.parse((await raw.next()).text).t, "welcome");
  raw.socket.setNoDelay(true);
  for (const byte of whole.subarray(50)) {
    raw.socket.write(Buffer.of(byte));
    await new Promise(setImmediate);
  }
  assert.deepEqual(await raw.next(), { opcode: 10, text: "hi", code: undefined });
  assert.equal(JSON.parse((await raw.next()).text).body, "a".repeat(300));
  raw.write(frame(8, Buffer.of(3, 232)));
  assert.equal((await raw.next()).code, 1000);
  assert.equal(await raw.next(), "end");
});

test("the size limit holds for one frame and for the sum of its pieces", async (t) => {
  const server = await start(t);
  const full = (bytes) => {
    const empty = send("a", { x: "" });
    return send("a", { x: "x".repeat(bytes - empty.length) });
  };
  const good = new Raw(server, path());
  await good.next();
  await good.next();
  good.write(frame(1, full(LIMITS.bytes)));
  assert.equal(JSON.parse((await good.next()).text).body, "a");
  good.write(frame(1, full(LIMITS.bytes).slice(0, 9000), { fin: false }), frame(0, full(LIMITS.bytes).slice(9000)));
  assert.equal(JSON.parse((await good.next()).text).body, "a");
  good.write(frame(1, "x".repeat(9000), { fin: false }), frame(0, "x".repeat(LIMITS.bytes - 9000 + 1)));
  assert.equal((await good.next()).code, CLOSE.malformed);
});

test("broken frames end the connection with the right code", async (t) => {
  const server = await start(t);
  const cases = {
    "unmasked": [frame(1, send("a"), { mask: false }), 1002],
    "reserved bit": [frame(1, send("a"), { reserved: 0x40 }), 1002],
    "unknown opcode": [frame(3, "a"), 1002],
    "continuation of nothing": [frame(0, "a"), 1002],
    "new message inside another": [Buffer.concat([frame(1, "a", { fin: false }), frame(1, "b")]), 1002],
    "long ping": [frame(9, "a".repeat(126)), 1002],
    "ping in pieces": [frame(9, "a", { fin: false }), 1002],
    "bad UTF-8": [frame(1, Buffer.of(0x22, 0xff, 0x22)), 1007],
    "binary": [frame(2, send("a")), CLOSE.malformed],
    "a terabyte announced": [frame(1, "", { length: 2 ** 40 }), CLOSE.malformed],
    "the largest length there is": [Buffer.from([0x81, 0xff, ...Array(8).fill(255)]), CLOSE.malformed],
  };
  for (const [name, [data, code]] of Object.entries(cases)) {
    const room = hex();
    const witness = new Peer(server, room);
    await witness.next();
    const raw = new Raw(server, path(room));
    await raw.next();
    await raw.next();
    raw.write(data);
    assert.equal((await raw.next()).code, code, name);
    assert.equal(await raw.next(), "end", name);
    assert.deepEqual([await witness.next(), await witness.next()], [{ t: "join", seat: 2 }, { t: "leave", seat: 2 }], name);
  }
});

test("a handshake without a header Node usually provides is refused, not fatal", async (t) => {
  const { server } = await start(t);
  const all = { upgrade: "websocket", "sec-websocket-version": "13", "sec-websocket-key": "AAAAAAAAAAAAAAAAAAAAAA==" };
  for (const missing of Object.keys(all)) {
    const socket = new PassThrough();
    server.emit("upgrade", { method: "GET", url: path(), headers: { ...all, [missing]: undefined } }, socket, Buffer.alloc(0));
    assert.match(String(socket.read()), /^HTTP\/1\.1 400 /, missing);
  }
});

test("a cable pulled: the others learn of it without anybody saying a word", async (t) => {
  const server = await start(t, { sweep: 20 });
  const room = hex();
  const a = new Peer(server, room);
  await a.next();
  const dead = new Raw(server, path(room));
  await dead.next();
  await dead.next();
  dead.write(frame(1, clock));
  await dead.next();
  dead.socket.pause(); // reads nothing, answers nothing, stays connected
  a.ws.send(clock);
  assert.deepEqual([(await a.next()).t, (await a.next()).t], ["join", "clock"]);
  server.skip(60_000);
  a.ws.send(clock);
  await a.next();
  server.skip(LIMITS.silent - 60_000 + 1000);
  assert.deepEqual(await a.next(), { t: "leave", seat: 2 });
  await eventually("the dead connection was not freed", () => [...server.sockets].filter((x) => !x.destroyed).length === 1);
});

test("an app that just quits is announced at once", async (t) => {
  const server = await start(t);
  const room = hex();
  const a = new Peer(server, room);
  await a.next();
  const raw = new Raw(server, path(room));
  await raw.next();
  await a.next();
  raw.socket.end(); // no close frame
  const begun = Date.now();
  assert.deepEqual(await a.next(), { t: "leave", seat: 2 });
  assert.ok(Date.now() - begun < 1000);
});

test("somebody who never reads is cut off instead of filling the memory", async (t) => {
  const server = await start(t);
  const room = hex();
  const slow = new Raw(server, path(room));
  await slow.next();
  await slow.next();
  slow.write(frame(1, clock));
  await slow.next();
  slow.socket.pause();
  const a = new Peer(server, room);
  await a.next();
  const big = send("a".repeat(16_000));
  let highest = 0;
  let left = false;
  for (let sent = 1; !left; sent++) {
    // Sooner than silence would end it: 8 x 10 s.
    assert.ok(sent < 450, "still connected after 7 MB");
    if (sent % 50 === 0) server.skip(10_000);
    a.ws.send(big);
    await a.until((x) => (left ||= x.t === "leave") || x.t === "msg");
    highest = Math.max(highest, ...[...server.sockets].map((socket) => socket.writableLength));
  }
  assert.ok(highest <= CAPS.queue + 17_000, `${highest} bytes queued`);
});

test("somebody who never reads and then hangs up halfway is freed", async (t) => {
  const server = await start(t);
  const raw = new Raw(server, path());
  await raw.next();
  await raw.next();
  raw.socket.pause();
  const [socket] = server.sockets;
  for (let sent = 1; socket.writableLength === 0; sent++) {
    assert.ok(sent < 450, "nothing ever waited");
    if (sent % 50 === 0) server.skip(10_000);
    raw.write(frame(1, send("a".repeat(16_000))));
    await sleep(1);
  }
  raw.socket.end();
  await eventually("the connection was not freed", () => socket.destroyed);
  assert.equal(server.rooms.values().next().value.sockets.size, 0);
});

test("an unfinished message costs its size, not the number of its pieces", async (t) => {
  setFlagsFromString("--expose-gc");
  const gc = runInNewContext("gc");
  // Buffers are given back a little after the collection. What is really held is there every time.
  const held = async () => {
    let least = Infinity;
    for (let i = 0; i < 5; i++) {
      await sleep(10);
      gc();
      const { heapUsed, external } = process.memoryUsage();
      least = Math.min(least, heapUsed + external);
    }
    return least;
  };
  const server = await start(t);
  const pieces = Buffer.concat([frame(1, "a", { fin: false }), ...Array(LIMITS.bytes - 1).fill(frame(0, "a", { fin: false }))]);
  const smallTalk = Buffer.concat(Array(8000).fill(frame(10, "a")));
  for (const [name, data, rest] of [["pieces", pieces, ""], ["a rest behind many frames", smallTalk, "\x81"]]) {
    const crowd = Array.from({ length: 20 }, () => new Raw(server, path()));
    for (const raw of crowd) assert.deepEqual([await raw.next(), (await raw.next()).opcode], ["101", 1]);
    const before = await held();
    for (const raw of crowd) raw.write(data, frame(9, "done"), Buffer.from(rest, "latin1"));
    for (const raw of crowd) assert.equal((await raw.next()).opcode, 10);
    const each = (await held() - before) / crowd.length;
    assert.ok(each < 40_000, `${name}: ${Math.round(each)} bytes held per connection`);
  }
});

test("empty rooms are forgotten, by time and by number", async (t) => {
  const server = await start(t, { rooms: 2 });
  const visit = async (room) => {
    const peer = new Peer(server, room);
    const welcome = await peer.next();
    peer.ws.send(send("kept", { keep: true }));
    await peer.next();
    peer.ws.close();
    await peer.next();
    return welcome;
  };
  const [one, two, three] = [hex(), hex(), hex()];
  await visit(one);
  server.skip(1000);
  await visit(two);
  await visit(three);
  assert.deepEqual([...server.rooms.keys()], [two, three]);
  assert.equal((await visit(two)).last.body, "kept");
  server.skip(LIMITS.empty + 1000);
  server.sweep();
  assert.equal(server.rooms.size, 0);
});

test("no more connections than allowed", async (t) => {
  const server = await start(t, { connections: 1 });
  const first = new Raw(server, path());
  assert.equal(await first.next(), "101");
  assert.equal(await new Raw(server, path()).next(), "end");
});

const COTURN = { TURN_URLS: "turn:turn.example:3478?transport=udp, turns:turn.example:5349?transport=tcp", TURN_SECRET: "north" };

/** The answer to somebody new, seen from `from`: the whole header a proxy would send. */
async function relay(server, from, room = hex()) {
  const peer = new Peer(server, room, hex(), from === undefined ? {} : { "X-Forwarded-For": from });
  await peer.next();
  peer.ws.send('{"t":"relay"}');
  const answer = await peer.until((x) => x.t === "relay");
  peer.ws.close();
  return answer.relay;
}

test("credentials for one's own coturn", async (t) => {
  const server = await start(t, {}, COTURN);
  const { urls, username, credential, expires, ...more } = await relay(server);
  assert.deepEqual(urls, ["turn:turn.example:3478?transport=udp", "turns:turn.example:5349?transport=tcp"]);
  assert.deepEqual(more, {});
  assert.match(username, /^\d{10}:[\w-]{12}$/);
  const left = expires - Date.now();
  assert.ok(left > 1_790_000 && left <= 1_800_000, `${left} ms`);
  assert.ok(Math.abs(Number(username.split(":")[0]) * 1000 - expires) <= 1000);
  // The same by another implementation: HMAC-SHA1 of the user name, base64.
  const key = await crypto.subtle.importKey("raw", Buffer.from("north"), { name: "HMAC", hash: "SHA-1" }, false, ["sign"]);
  assert.equal(credential, Buffer.from(await crypto.subtle.sign("HMAC", key, Buffer.from(username))).toString("base64"));
  assert.notEqual((await relay(server)).username, username);
});

test("without a complete setup the answer is no", async (t) => {
  for (const env of [undefined, {}, { TURN_URLS: COTURN.TURN_URLS }, { TURN_SECRET: "north" }, { ...COTURN, TURN_URLS: "" },
    { ...COTURN, TURN_SECRET: "" }, { ...COTURN, TURN_URLS: "turn:a.example,https://b.example" }, { ...COTURN, TURN_URLS: "a.example" }]) {
    assert.equal(await relay(await start(t, {}, env)), null, JSON.stringify(env));
  }
});

test("24 an hour for an address, which is the last one the proxy names", async (t) => {
  const server = await start(t, {}, COTURN);
  for (let i = 0; i < 24; i++) assert.ok(await relay(server, `10.0.0.${i}, 192.0.2.7`), `${i}`);
  assert.equal(await relay(server, "198.51.100.1, 192.0.2.7"), null, "what the client claims does not matter");
  assert.equal(await relay(server, "::ffff:192.0.2.7"), null);
  assert.ok(await relay(server, "192.0.2.8"));
  for (let i = 0; i < 24; i++) assert.ok(await relay(server, `2001:db8:1:2::${i}`));
  assert.equal(await relay(server, "2001:db8:1:2:ffff::1"), null, "one /64 is one address");
  assert.ok(await relay(server, "2001:db8:1:3::1"));
  assert.equal(await relay(server, "192.0.2.9, unknown"), null, "no sense, no credential");
  for (let i = 0; i < 26; i++) assert.ok(await relay(server), "without a proxy nobody can tell them apart");
  server.skip(3_600_000);
  assert.ok(await relay(server, "192.0.2.7"));
});

test("whoever connects directly cannot name another address", async (t) => {
  const server = await start(t, {}, COTURN);
  server.server.on("connection", (socket) => Object.defineProperty(socket, "remoteAddress", { value: "203.0.113.5" }));
  for (let i = 0; i < 24; i++) assert.ok(await relay(server, `192.0.2.${i}`));
  assert.equal(await relay(server, "192.0.2.99"), null);
});

test("the server's time does not follow a clock that is set back", async (t) => {
  const real = Date.now;
  let back = 0;
  t.mock.method(Date, "now", () => real() - back); // before the server takes hold of it
  const { server } = createWatchServer();
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const peer = new Peer(server.address(), hex());
  t.after(() => {
    peer.ws.close();
    server.close();
  });
  const { now } = await peer.next();
  assert.ok(Math.abs(now - real()) < 60_000);
  back = 3_600_000;
  peer.ws.send(clock);
  const later = (await peer.next()).now;
  assert.ok(Number.isInteger(later) && later >= now && later < now + 60_000, `${later - now} ms`);
});

test("the command prints one line and nothing else, whatever happens in its rooms", async (t) => {
  const child = spawn(process.execPath, [fileURLToPath(new URL("serve.js", import.meta.url)), "--port", "0"], { env: { ...process.env, ...COTURN } });
  t.after(() => child.kill());
  let output = "";
  const ready = new Promise((resolve) => child.stdout.on("data", (chunk) => resolve(output += chunk)));
  child.stderr.on("data", (chunk) => (output += chunk));
  await ready;
  const [line, port] = /^listening on http:\/\/127\.0\.0\.1:(\d+)\n/.exec(output);

  const room = hex();
  const four = [];
  for (let i = 0; i < 4; i++) {
    four.push(new Peer({ port }, room));
    await four[i].next();
  }
  assert.deepEqual(await new Peer({ port }, room).next(), { code: CLOSE.full });
  four[0].ws.send(send("state", { keep: true }));
  await four[3].until((x) => x.body === "state");
  four[0].ws.send('{"t":"relay"}');
  assert.ok((await four[0].until((x) => x.t === "relay")).relay.credential);
  four[1].ws.send("nonsense");
  await four[1].until((x) => x.code);
  for (const i of [0, 2, 3]) {
    four[i].ws.close();
    await four[i].until((x) => x.code);
  }
  assert.equal((await fetch(`http://127.0.0.1:${port}/health`)).status, 200);
  child.kill();
  await once(child, "close");
  assert.equal(output, line);
});
