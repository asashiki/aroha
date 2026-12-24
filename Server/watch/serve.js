// Runs room.js on your own machine with nothing but Node: `node serve.js [--host 127.0.0.1] [--port 8787]`.
// Rooms live in memory. Put a reverse proxy with a certificate in front; clients only accept wss. Nothing here may log.
// TURN_URLS and TURN_SECRET in the environment make it hand out credentials for your own coturn.
import { isUtf8 } from "node:buffer";
import { createHash, createHmac, randomBytes } from "node:crypto";
import { realpathSync } from "node:fs";
import { createServer } from "node:http";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { Desk, isTurn, keysOf, networksOf, RELAY } from "./relay.js";
import { CLOSE, HEALTH, LIMITS, Room, route } from "./room.js";

export const CAPS = {
  connections: 1000,
  rooms: 5000, // empty ones are kept for ten minutes
  queue: 256 * 1024, // bytes waiting for a client that does not read
  linger: 3_000, // for the peer's half of a close, and for what it has yet to read
  sweep: 15_000,
};

/** The machine may correct its clock, and a room would stand still until the time had caught up. This only goes on. */
const steady = () => Math.floor(performance.timeOrigin + performance.now());

/** The HTTP server, not yet listening, and the sweep it runs on a timer. */
export function createWatchServer(clock = steady, env = {}) {
  const relay = coturn(env, clock);
  const rooms = new Map(); // id -> { room, sockets, due }

  function open(id) {
    let entry = rooms.get(id);
    if (!entry) {
      if (rooms.size >= CAPS.rooms) forgetOldest();
      entry = { sockets: new Set(), due: Infinity };
      entry.room = new Room({
        sockets: () => [...entry.sockets],
        save() {},
        alarm: (at) => (entry.due = at),
        clear: () => rooms.delete(id),
        relay: async (client) => entry.room.relay(client, (await relay?.(client.who).catch(() => null)) ?? null),
      }, null, clock());
      rooms.set(id, entry);
    }
    return entry;
  }

  // Fewer connections than rooms are allowed, so there is always an empty one.
  function forgetOldest() {
    const empty = [...rooms].filter(([, entry]) => entry.sockets.size === 0);
    rooms.delete(empty.reduce((a, b) => (b[1].due < a[1].due ? b : a))[0]);
  }

  function sweep() {
    const now = clock();
    for (const { room, due } of [...rooms.values()]) {
      if (due <= now) room.alarm(now);
      else room.sweep(now);
    }
    relay?.tidy();
  }

  const server = createServer((request, response) => {
    if (request.url === "/health") return response.setHeader("Content-Type", "application/json").end(HEALTH);
    response.statusCode = route(request.url) ? 426 : 404;
    response.end();
  });
  server.maxConnections = CAPS.connections;

  server.on("upgrade", (request, socket, head) => {
    socket.on("error", () => {}); // "close" follows
    const target = route(request.url);
    const key = request.headers["sec-websocket-key"];
    if (!target) return refuse(socket, "404 Not Found");
    // Some versions of Node drop headers beyond the first thousand, `Upgrade` too, after having acted on it.
    if (request.method !== "GET" || request.headers.upgrade?.toLowerCase() !== "websocket"
        || request.headers["sec-websocket-version"] !== "13" || !/^[\w+/]{22}==$/.test(key)) {
      return refuse(socket, "400 Bad Request");
    }
    const accept = createHash("sha1").update(`${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11`).digest("base64");
    socket.write("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
      + `Sec-WebSocket-Accept: ${accept}\r\n\r\n`);

    const entry = open(target.room);
    const client = new Client(socket, {
      message: (data) => entry.room.message(client, data, clock()),
      closed: () => {
        entry.room.closed(client, clock());
        entry.sockets.delete(client);
      },
    }, { ...target, address: addressOf(request, socket) });
    const now = clock();
    if (!entry.room.admits(target.token, now)) return client.close(CLOSE.full, "room is full");
    entry.sockets.add(client);
    entry.room.connect(client, target.token, now);
    client.read(head);
  });

  const timer = setInterval(sweep, CAPS.sweep).unref();
  server.on("close", () => clearInterval(timer));
  return { server, sweep, rooms };
}

function refuse(socket, status) {
  socket.end(`HTTP/1.1 ${status}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`, () => socket.destroy());
}

/** The peer's address, or behind a proxy on this machine the one that the proxy put last. */
function addressOf(request, socket) {
  const direct = socket.remoteAddress ?? "";
  if (!/^(::1|(::ffff:)?127\..*)$/.test(direct)) return direct;
  return request.headers["x-forwarded-for"]?.split(",").at(-1).trim();
}

/** Asks a desk of its own for `{ token, room, address }`, or undefined when no coturn is set up. */
function coturn({ TURN_URLS, TURN_SECRET: secret }, clock) {
  const urls = TURN_URLS?.split(",").map((url) => url.trim()) ?? [];
  if (!secret || !urls.length || !urls.every(isTurn)) return undefined;
  const desk = new Desk({
    now: clock,
    save() {},
    alarm() {},
    clear() {},
    mint() {
      // coturn's `use-auth-secret`: it can check these without having heard of them, by its own machine's clock.
      const username = `${Math.floor((Date.now() + RELAY.life) / 1000)}:${randomBytes(9).toString("base64url")}`;
      return { urls, username, credential: createHmac("sha1", secret).update(username).digest("base64") };
    },
  });
  const ask = async ({ token, room, address }) => {
    // Without a proxy's word there is nothing to count by; an address that makes no sense is refused.
    const networks = address === undefined ? [] : networksOf(address);
    return networks && desk.issue(await keysOf(secret, { token, room, networks }));
  };
  return Object.assign(ask, { tidy: () => void desk.tick() });
}

/** The server's end of one WebSocket (RFC 6455, no extensions). */
class Client {
  attachment = null;
  who; // { token, room, address }, for the relay's counts
  #socket;
  #events;
  #open = true;
  #rest = Buffer.alloc(0); // a frame still arriving
  #parts = null; // a message still arriving: { text, data, size }

  constructor(socket, events, who) {
    this.who = who;
    this.#socket = socket;
    this.#events = events;
    socket.on("data", (chunk) => this.read(chunk));
    socket.on("end", () => this.#gone());
    socket.on("close", () => this.#gone());
  }

  send(text) {
    this.#write(1, Buffer.from(text));
  }

  close(code, reason = "") {
    if (!this.#open) return;
    const payload = Buffer.alloc(2 + reason.length);
    payload.writeUInt16BE(code);
    payload.write(reason, 2);
    this.#write(8, payload);
    this.#end();
  }

  read(chunk) {
    if (!this.#open) return;
    let data = Buffer.concat([this.#rest, chunk]);
    while (this.#open) {
      const frame = readFrame(data, LIMITS.bytes - (this.#parts?.size ?? 0));
      if (!frame) break;
      if (frame.fail) return this.#fail(frame.fail);
      data = data.subarray(frame.end);
      this.#take(frame);
    }
    if (!this.#open) return;
    // Copied: a slice would keep everything it came with in memory.
    this.#rest = Buffer.alloc(data.length);
    data.copy(this.#rest);
  }

  #take({ fin, opcode, payload }) {
    if (opcode === 8) return this.#fail(payload.length >= 2 ? 1000 : 1005);
    if (opcode === 9) return this.#write(10, payload);
    if (opcode === 10) return;
    if ((opcode === 0) !== (this.#parts !== null)) return this.#fail(1002);
    let data = payload;
    if (!fin || this.#parts) {
      // One buffer for the whole message, however many pieces it comes in.
      this.#parts ??= { text: opcode === 1, data: Buffer.alloc(LIMITS.bytes), size: 0 };
      payload.copy(this.#parts.data, this.#parts.size);
      this.#parts.size += payload.length;
      if (!fin) return;
      data = this.#parts.data.subarray(0, this.#parts.size);
    }
    const text = this.#parts?.text ?? opcode === 1;
    this.#parts = null;
    if (text && !isUtf8(data)) return this.#fail(1007);
    this.#events.message(text ? data.toString() : data);
  }

  #fail(code) {
    this.close(code === 1005 ? 1000 : code);
    this.#gone();
  }

  #gone() {
    if (this.#open) this.#end();
    this.#events.closed();
  }

  /** Our half ends now, the peer's within CAPS.linger. Destroying at once could swallow a close frame. */
  #end() {
    this.#open = false;
    this.#rest = this.#parts = null;
    this.#socket.end();
    setTimeout(() => this.#socket.destroy(), CAPS.linger).unref();
  }

  #write(opcode, payload) {
    if (!this.#open) return;
    const long = payload.length > 125;
    const header = Buffer.alloc(long ? (payload.length > 65_535 ? 10 : 4) : 2);
    header[0] = 0x80 | opcode;
    header[1] = long ? (header.length === 10 ? 127 : 126) : payload.length;
    if (header.length === 4) header.writeUInt16BE(payload.length, 2);
    if (header.length === 10) header.writeBigUInt64BE(BigInt(payload.length), 2);
    this.#socket.write(Buffer.concat([header, payload]));
    if (this.#socket.writableLength > CAPS.queue) this.#socket.destroy();
  }
}

/** The first frame in `data`: null while incomplete, `{ fail }` with a close code when it is not acceptable. */
function readFrame(data, room) {
  if (data.length < 2) return null;
  const fin = data[0] >= 0x80;
  const opcode = data[0] & 0x0f;
  const control = opcode >= 8;
  const masked = data[1] >= 0x80;
  let length = data[1] & 0x7f;
  if (data[0] & 0x70 || !masked || ![0, 1, 2, 8, 9, 10].includes(opcode)) return { fail: 1002 };
  if (control && (!fin || length > 125)) return { fail: 1002 };
  let start = 2;
  if (length === 126) {
    if (data.length < 4) return null;
    length = data.readUInt16BE(2);
    start = 4;
  } else if (length === 127) {
    if (data.length < 10) return null;
    length = Number(data.readBigUInt64BE(2));
    start = 10;
  }
  // Refused by its header, before any of it is kept.
  if (!control && length > room) return { fail: CLOSE.malformed };
  const end = start + 4 + length;
  if (data.length < end) return null;
  const payload = Buffer.alloc(length);
  for (let i = 0; i < length; i++) payload[i] = data[start + 4 + i] ^ data[start + (i & 3)];
  return { fin, opcode, payload, end };
}

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const { values } = parseArgs({
    options: { host: { type: "string", default: "127.0.0.1" }, port: { type: "string", default: "8787" } },
  });
  const { server } = createWatchServer(Date.now, process.env);
  server.listen(Number(values.port), values.host, () => {
    const { address, port, family } = server.address();
    console.log(`listening on http://${family === "IPv6" ? `[${address}]` : address}:${port}`);
  });
}
