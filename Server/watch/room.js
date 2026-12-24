// One room of docs/WATCH_PROTOCOL.md: seats, order, the kept message, limits. No platform calls, no clock, no timers,
// so worker.js (Cloudflare) and serve.js (self-hosted) run the same rules and tests can drive time.

const MINUTE = 60_000;

export const LIMITS = {
  seats: 4,
  bytes: 16_384, // one message, as UTF-8
  messages: 60, // per connection and `window`
  window: 10_000,
  reserve: MINUTE, // a seat waits this long for its token
  silent: 1.5 * MINUTE, // clients send `clock` every 30 s
  mute: 10_000, // the same for someone who never said a word, though clients do at once: our answer never got there
  relay: 5_000, // between two questions of a seat for the voice relay
  asks: 12, // such questions per connection and hour: the room has to stay awake for the answer, and that is billed
  // The longest `body` an attachment takes. Cloudflare allows 16384 bytes for everything in it, the times of `asks` too;
  // the longest state our clients make has about 2700.
  attached: 8_000,
  empty: 10 * MINUTE, // then the room is forgotten
  recheck: 60 * MINUTE, // in case nothing ever tells that the last one is gone
};

export const CLOSE = { silent: 4000, full: 4001, replaced: 4002, flood: 4008, malformed: 4010 };

export const HEALTH = '{"ok":true,"v":1}';

/** `{ room, token }` for a valid path and query, else null. */
export function route(target) {
  const match = /^\/v1\/rooms\/([0-9a-f]{32})\?member=([0-9a-f]{32})$/.exec(target);
  return match && { room: match[1], token: match[2] };
}

/** The fields the room acts on, or null when the message breaks the protocol. */
function parse(data) {
  if (typeof data !== "string" || data.length > LIMITS.bytes) return null;
  if (new TextEncoder().encode(data).length > LIMITS.bytes) return null;
  let message;
  try {
    message = JSON.parse(data);
  } catch {
    return null;
  }
  const { t, c, body, keep, to } = message ?? {};
  if (t === "clock") return Number.isFinite(c) ? { t, c } : null;
  if (t === "relay") return { t };
  if (t !== "send" || typeof body !== "string" || !/^[\w-]+$/.test(body)) return null;
  if (keep !== undefined && typeof keep !== "boolean") return null;
  if (to !== undefined && (keep || !Number.isInteger(to) || to < 1 || to > LIMITS.seats)) return null;
  return { t, body, keep, to };
}

/**
 * The host gives `sockets()` (every open socket; closing ones may still be in it), `save(state)`, `alarm(at)` and
 * `clear()`. A socket has `send(text)`, `close(code, reason)` and a small `attachment` that lives as long as it does.
 * `relay(socket)` asks for a credential for the voice relay; the host answers with `Room.relay` when it knows.
 * State and attachments are all a room needs to continue in a new instance; only the rate counters start over.
 */
export class Room {
  #host;
  #state;
  #recent = new Map(); // seat -> times of the messages in the current window

  constructor(host, state, now) {
    this.#host = host;
    this.#state = state ?? fresh();
    const [peer] = this.#peers();
    if (peer) {
      const { seq, last, kept } = peer.attachment;
      Object.assign(this.#state, { seq, last, kept });
    } else if (this.#present().length) {
      // All were cut off, by a crash or an update. What is stored may be old by now; null makes them send what they know.
      Object.assign(this.#state, { last: null, kept: 0 });
    }
    // Connections that ended while nobody was looking.
    for (const seat of this.#present()) if (!this.#socket(seat)) this.#leave(seat, now);
  }

  /**
   * Ask before `connect`. If there is no seat, the host itself closes with CLOSE.full, because a Durable Object could
   * do that only with a socket that keeps it awake.
   */
  admits(token, now) {
    this.sweep(now);
    return this.#seatFor(token, now) !== undefined;
  }

  connect(socket, token, now) {
    const { seats } = this.#state;
    const seat = this.#seatFor(token, now);

    const previous = this.#socket(seat);
    const wasEmpty = this.#present().length === 0;
    // Also unique after the room was cleared, so a late event never matches somebody else's connection.
    const id = Math.max(now, this.#state.newest + 1);
    this.#state.newest = id;
    seats[seat] = { token, id, left: null };
    socket.attachment = { seat, id, seen: now, spoke: false, ...this.#memory() };
    this.#recent.delete(seat);
    this.#host.save(this.#state);
    if (wasEmpty) this.#host.alarm(now + LIMITS.recheck);

    previous?.close(CLOSE.replaced, "connected again elsewhere");
    socket.send(JSON.stringify({ t: "welcome", seat, now, seats: this.#present(), last: this.#state.last }));
    this.#broadcast({ t: "join", seat }, seat);
  }

  message(socket, data, now) {
    const seat = this.#seatOf(socket);
    if (!seat) return;
    socket.attachment = { ...socket.attachment, seen: now, spoke: true };
    this.sweep(now);
    if (!this.#seatOf(socket)) return; // he has gone and is not listed any more, so the sweep let go of him too

    if (this.#floods(seat, now)) return this.#expel(seat, now, CLOSE.flood, "too many messages");
    const message = parse(data);
    if (!message) return this.#expel(seat, now, CLOSE.malformed, "malformed message");

    const { t, c, body, keep, to } = message;
    if (t === "clock") return socket.send(JSON.stringify({ t, c, now }));
    if (t === "relay") return this.#askRelay(socket, now);
    if (to) return this.#socket(to)?.send(JSON.stringify({ t: "msg", from: seat, now, body }));

    const out = { t: "msg", from: seat, seq: ++this.#state.seq, now, body };
    if (keep) Object.assign(this.#state, { last: out, kept: now });
    this.#remind();
    this.#broadcast(out);
  }

  /** Every write to storage costs money, so a message only goes to the attachments: to all, whoever leaves first. */
  #remind() {
    for (const peer of this.#peers()) peer.attachment = { ...peer.attachment, ...this.#memory() };
  }

  /**
   * What a sleeping room must not forget; `kept` is the time of the newest kept message. If that one does not fit, there
   * is none rather than an old one.
   */
  #memory() {
    const { seq, last, kept } = this.#state;
    return { seq, last: last?.body.length <= LIMITS.attached ? last : null, kept };
  }

  /** The answer for a socket that asked, null for no. Nothing waits for it, so the seat may be somebody else's by now. */
  relay(socket, relay) {
    if (this.#seatOf(socket)) socket.send(JSON.stringify({ t: "relay", relay }));
  }

  #askRelay(socket, now) {
    const asked = (socket.attachment.asked ?? []).filter((time) => now - time < 60 * MINUTE);
    if (now - asked.at(-1) < LIMITS.relay || asked.length >= LIMITS.asks) return this.relay(socket, null);
    socket.attachment = { ...socket.attachment, asked: [...asked, now] };
    this.#host.relay(socket);
  }

  closed(socket, now) {
    this.#recall(socket.attachment);
    const seat = this.#seatOf(socket);
    if (seat) this.#leave(seat, now);
    this.sweep(now);
  }

  /**
   * The close of the last ones wakes a sleeping room. If the host does not list them any more, the constructor has just
   * taken that for a crash, but they still know the newest kept message. Not so somebody who had left before them, or
   * before the room was cleared, and since then a newer one may have come.
   */
  #recall(attachment) {
    const state = this.#state;
    const holder = attachment && state.seats[attachment.seat];
    if (holder?.id !== attachment?.id || holder?.left !== state.empty || attachment.kept <= state.kept) return;
    const { seq, last, kept } = attachment;
    Object.assign(state, { seq: Math.max(seq, state.seq), last, kept });
    this.#remind();
    this.#host.save(state);
  }

  alarm(now) {
    this.sweep(now);
    const { empty } = this.#state;
    if (this.#present().length) return this.#host.alarm(now + LIMITS.recheck);
    if (now - empty < LIMITS.empty) return this.#host.alarm(empty + LIMITS.empty);
    this.#state = fresh();
    this.#host.clear();
  }

  /** Lets go of peers that vanished without a word. Every event does this first; a host with timers may do it more often. */
  sweep(now) {
    for (const seat of this.#present()) {
      const peer = this.#socket(seat)?.attachment;
      if (!peer) this.#leave(seat, now); // gone from the host before its close event
      else if (now - peer.seen > (peer.spoke ? LIMITS.silent : LIMITS.mute)) this.#expel(seat, now, CLOSE.silent, "silent");
    }
  }

  /** Its own seat, a free one, the longest abandoned one, or undefined. */
  #seatFor(token, now) {
    const { seats } = this.#state;
    const all = Array.from({ length: LIMITS.seats }, (_, i) => i + 1);
    for (const seat of all) if (seats[seat]?.left != null && now - seats[seat].left >= LIMITS.reserve) delete seats[seat];
    return all.find((seat) => seats[seat]?.token === token)
      ?? all.find((seat) => !seats[seat])
      ?? all.filter((seat) => seats[seat].left !== null).sort((a, b) => seats[a].left - seats[b].left)[0];
  }

  #present() {
    return Object.keys(this.#state.seats).map(Number).filter((seat) => this.#state.seats[seat].left === null);
  }

  /** The seat this socket speaks for: none once it left or was replaced. */
  #seatOf({ attachment }) {
    const holder = attachment && this.#state.seats[attachment.seat];
    return holder && holder.left === null && holder.id === attachment.id ? attachment.seat : undefined;
  }

  /** The sockets that speak for a seat. */
  #peers() {
    return this.#host.sockets().filter((socket) => this.#seatOf(socket));
  }

  #socket(seat) {
    return this.#peers().find((socket) => socket.attachment.seat === seat);
  }

  #broadcast(message, except) {
    const text = JSON.stringify(message);
    for (const socket of this.#peers()) if (socket.attachment.seat !== except) socket.send(text);
  }

  #leave(seat, now) {
    this.#state.seats[seat].left = now;
    if (!this.#present().length) {
      this.#state.empty = now;
      this.#host.alarm(now + LIMITS.empty);
    }
    this.#host.save(this.#state);
    this.#broadcast({ t: "leave", seat });
  }

  #expel(seat, now, code, reason) {
    const socket = this.#socket(seat);
    this.#leave(seat, now);
    socket.close(code, reason);
  }

  #floods(seat, now) {
    const recent = (this.#recent.get(seat) ?? []).filter((time) => now - time < LIMITS.window);
    recent.push(now);
    this.#recent.set(seat, recent);
    return recent.length > LIMITS.messages;
  }
}

function fresh() {
  return { seq: 0, last: null, kept: 0, seats: {}, newest: 0, empty: 0 };
}
