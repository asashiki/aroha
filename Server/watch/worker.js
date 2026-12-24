// Runs room.js on Cloudflare: one Durable Object per room, asleep between messages, and one more for the voice relay.
// Nothing here may log.
import { DurableObject } from "cloudflare:workers";
import { cloudflare, Desk, keysOf, networksOf, RELAY } from "./relay.js";
import { CLOSE, HEALTH, Room, route } from "./room.js";

export default {
  async fetch(request, env) {
    const { pathname, search } = new URL(request.url);
    if (pathname === "/health") return new Response(HEALTH, { headers: { "Content-Type": "application/json" } });
    const target = request.method === "GET" && route(pathname + search);
    if (!target) return new Response(null, { status: 404 });
    if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") {
      return new Response(null, { status: 426, headers: { Upgrade: "websocket" } });
    }
    // Only this worker knows the address. Nobody else may say under which keys somebody is counted.
    const headers = new Headers(request.headers);
    headers.delete(KEYS);
    const networks = cloudflare(env) && networksOf(request.headers.get("CF-Connecting-IP") ?? "");
    if (networks) headers.set(KEYS, (await keysOf(env.TURN_KEY_API_TOKEN, { ...target, networks })).join());
    const room = env.ROOMS.get(env.ROOMS.idFromName(target.room));
    const answer = await room.fetch(new Request(request, { headers }));
    if (answer.status !== FULL) return answer;
    // Said here, because in the object it takes a socket that keeps it awake, and paid for, until the client lets go.
    const { 0: client, 1: server } = new WebSocketPair();
    server.accept();
    server.close(CLOSE.full, "room is full");
    return new Response(null, { status: 101, webSocket: client });
  },
};

/** The object's answer to the worker above when there is no seat. */
const FULL = 409;

/** Request header between the worker and the object: what the relay counts this connection by. */
const KEYS = "X-Relay-Keys";

/** How long a room waits for the relay desk, in ms. */
const PATIENCE = 4000;

export class WatchRoom extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    const { storage } = ctx;
    // Unawaited writes are safe: the runtime holds back outgoing messages until they are stored.
    this.room = new Room({
      sockets: () => ctx.getWebSockets().map(wrap),
      save: (state) => storage.kv.put("room", state),
      alarm: (at) => void storage.setAlarm(at),
      clear: () => void storage.deleteAll(),
      relay: (socket) => void this.askRelay(socket),
    }, storage.kv.get("room"), Date.now());
  }

  fetch(request) {
    const { pathname, search } = new URL(request.url);
    const { token } = route(pathname + search);
    const now = Date.now();
    if (!this.room.admits(token, now)) return new Response(null, { status: FULL });
    const { 0: client, 1: server } = new WebSocketPair();
    // Tags outlast hibernation, like attachments.
    this.ctx.acceptWebSocket(server, request.headers.get(KEYS)?.split(",") ?? []);
    this.room.connect(wrap(server), token, now);
    return new Response(null, { status: 101, webSocket: client });
  }

  async askRelay(socket) {
    const keys = this.ctx.getTags(socket.ws);
    let answer = null;
    if (keys.length) {
      let timer;
      const late = new Promise((resolve) => (timer = setTimeout(resolve, PATIENCE, null)));
      try {
        answer = await Promise.race([this.env.RELAY.get(this.env.RELAY.idFromName("desk")).issue(keys), late]);
      } catch {}
      clearTimeout(timer);
    }
    this.room.relay(socket, answer);
  }

  webSocketMessage(ws, data) {
    this.room.message(wrap(ws), data, Date.now());
  }

  webSocketClose(ws) {
    this.room.closed(wrap(ws), Date.now());
    ws.close(); // the runtime leaves the answer to us, and the client waits for it
  }

  webSocketError(ws) {
    this.room.closed(wrap(ws), Date.now());
  }

  alarm() {
    this.room.alarm(Date.now());
  }
}

/** The one object that knows all credentials. Rooms ask it and go on without waiting. */
export class RelayDesk extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    const { storage } = ctx;
    const api = cloudflare(env, fetch);
    this.desk = api && new Desk({
      ...api,
      now: Date.now,
      save: (state) => storage.kv.put("desk", state),
      alarm: (at) => storage.setAlarm(at),
      clear: () => storage.deleteAll(),
    }, storage.kv.get("desk"));
  }

  async issue(keys) {
    return (await this.desk?.issue(keys)) ?? null;
  }

  async alarm() {
    const { storage } = this.ctx;
    try {
      if (this.desk) await this.desk.tick();
      else await storage.deleteAll(); // the secrets were taken away meanwhile
    } catch {
      // Whatever went wrong, somebody has to look again. If even this fails, the runtime repeats the alarm by itself.
      await storage.setAlarm(Date.now() + RELAY.check);
    }
  }
}

function wrap(ws) {
  return {
    ws,
    get attachment() {
      return ws.deserializeAttachment();
    },
    set attachment(value) {
      ws.serializeAttachment(value);
    },
    send(text) {
      // A socket whose peer just vanished throws until its close event arrives.
      try {
        ws.send(text);
      } catch {}
    },
    close(code, reason) {
      ws.close(code, reason);
    },
  };
}
