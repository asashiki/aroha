import assert from "node:assert/strict";
import test from "node:test";
import { serialize } from "node:v8";
import { CLOSE, LIMITS, Room, route } from "./room.js";

const T0 = 1_790_000_000_000;
const token = (n) => n.toString(16).padStart(32, "0");
const send = (body, more) => JSON.stringify({ t: "send", body, ...more });
const keep = (body) => send(body, { keep: true });
const clock = (c = 1) => JSON.stringify({ t: "clock", c });
const RELAY = JSON.stringify({ t: "relay" });

/**
 * A host in memory. Like the real ones it keeps copies. Somebody going away and the close event are two steps, and
 * Cloudflare does not promise that `sockets()` has the connection in between: one kind of host `lists` it, the other not.
 */
class World {
  now = T0;
  sockets = [];
  closing = []; // gone, their close events are still to come
  saved = null;
  due = null;
  rows = 0; // what Cloudflare charges for
  log = []; // everything that left the room
  asked = []; // sockets that want the relay
  opened = 0;
  room;

  constructor(lists = true) {
    this.lists = lists;
    this.wake();
  }

  /** A new Room from what survives hibernation. */
  wake() {
    this.room = new Room({
      sockets: () => this.sockets,
      save: (state) => {
        this.rows++;
        this.saved = structuredClone(state);
      },
      alarm: (at) => {
        this.rows++;
        this.due = at;
        this.log.push(["alarm", at]);
      },
      clear: () => {
        this.saved = null;
        this.log.push(["clear"]);
      },
      relay: (socket) => {
        this.asked.push(socket);
        this.log.push(["relay", socket.name]);
      },
    }, structuredClone(this.saved), this.now);
  }

  open(who) {
    const { log } = this;
    let attachment = null;
    const socket = {
      name: ++this.opened,
      got: [],
      code: null,
      gone: false,
      words: [],
      seq: 0,
      get attachment() {
        return structuredClone(attachment);
      },
      set attachment(value) {
        assert.ok(serialize(value).length <= 16_384, "more than Cloudflare takes");
        attachment = structuredClone(value);
      },
      send(text) {
        assert.equal(this.code, null, "sent to a closed socket");
        if (this.gone) return;
        const message = JSON.parse(text);
        const seq = message.t === "welcome" ? message.last?.seq : message.seq;
        if (seq) assert.ok(seq > this.seq, `${seq} came after ${this.seq}`);
        this.seq = seq ?? this.seq;
        this.got.push(message);
        log.push([this.name, text]);
      },
      close(code) {
        assert.equal(this.code, null, "closed twice");
        this.code = code;
        log.push([this.name, code]);
      },
    };
    if (!this.room.admits(token(who), this.now)) socket.close(CLOSE.full);
    else {
      this.sockets.push(socket);
      this.room.connect(socket, token(who), this.now);
    }
    return socket;
  }

  /** The peer goes away, or answers our close. What he said last may still be on its way. */
  leave(socket, words = []) {
    socket.words = [...words];
    socket.gone = true;
    this.closing.push(socket);
    if (!this.lists) this.sockets = this.sockets.filter((other) => other !== socket);
  }

  /** Its close event arrives. */
  tell(socket) {
    this.room.closed(socket, this.now);
    for (const list of ["sockets", "closing"]) this[list] = this[list].filter((other) => other !== socket);
  }

  /** The next of its events arrives: something he still said, which is returned, or the close. */
  arrive(socket) {
    const word = socket.words.shift();
    if (word === undefined) this.tell(socket);
    else this.say(socket, word);
    return word;
  }

  drop(socket) {
    this.leave(socket);
    this.tell(socket);
  }

  say(socket, data) {
    this.room.message(socket, data, this.now);
  }

  /** What every real client does at once: ask for the time. */
  settle() {
    for (const socket of this.sockets) {
      if (socket.code !== null) continue;
      this.say(socket, clock());
      socket.got.pop();
    }
  }

  wait(ms) {
    this.now += ms;
  }
}

/** What arrived since the last call. */
const take = (socket) => socket.got.splice(0);
const seatOf = (socket) => socket.got.find(({ t }) => t === "welcome").seat;

// Everywhere else the tests use the names, so that they stay readable; what clients rely on is written out here.
test("the published numbers", () => {
  assert.deepEqual(CLOSE, { silent: 4000, full: 4001, replaced: 4002, flood: 4008, malformed: 4010 });
  assert.deepEqual(LIMITS, {
    seats: 4, bytes: 16_384, messages: 60, window: 10_000, reserve: 60_000, silent: 90_000, mute: 10_000, relay: 5_000,
    asks: 12, attached: 8_000, empty: 600_000, recheck: 3_600_000,
  });
});

test("paths and tokens", () => {
  const room = "0123456789abcdef".repeat(2);
  assert.deepEqual(route(`/v1/rooms/${room}?member=${token(7)}`), { room, token: token(7) });
  for (const bad of [
    "/", "/v1/rooms/", `/v1/rooms/${room}`, `/v1/rooms/${room}?member=`, `/v1/rooms/${room}?member=${token(7)}0`,
    `/v1/rooms/${room}?member=${token(7)}&x=1`, `/v1/rooms/${room}?x=1&member=${token(7)}`,
    `/v1/rooms/${room.toUpperCase()}?member=${token(7)}`, `/v1/rooms/${room.slice(1)}?member=${token(7)}`,
    `/v1/rooms/${room}/?member=${token(7)}`, `/v2/rooms/${room}?member=${token(7)}`, `/v1/rooms/${room}?member=${token(7)}\n`,
  ]) assert.equal(route(bad), null, bad);
});

test("seats fill from 1 and everyone hears about it", () => {
  const w = new World();
  const a = w.open(1);
  assert.deepEqual(take(a), [{ t: "welcome", seat: 1, now: T0, seats: [1], last: null }]);
  w.wait(5);
  const b = w.open(2);
  assert.deepEqual(take(b), [{ t: "welcome", seat: 2, now: T0 + 5, seats: [1, 2], last: null }]);
  assert.deepEqual(take(a), [{ t: "join", seat: 2 }]);
  w.drop(a);
  assert.deepEqual(take(b), [{ t: "leave", seat: 1 }]);
  assert.equal(seatOf(w.open(3)), 3, "seat 1 is still kept for its token");
});

test("the fifth person is turned away and disturbs nobody", () => {
  const w = new World();
  const four = [1, 2, 3, 4].map((who) => w.open(who));
  four.forEach(take);
  const fifth = w.open(5);
  assert.equal(fifth.code, CLOSE.full);
  assert.deepEqual(fifth.got, []);
  w.say(fifth, send("x"));
  w.drop(fifth);
  for (const socket of four) assert.deepEqual(take(socket), []);
});

test("a reservation holds for 60 s, unless somebody has no other seat", () => {
  const w = new World();
  const [a, b] = [1, 2, 3, 4].map((who) => w.open(who));
  w.drop(b);
  w.wait(1000);
  w.drop(a);
  assert.equal(seatOf(w.open(1)), 1, "back to the same seat");

  const e = w.open(5);
  assert.equal(seatOf(e), 2, "the last seat, although token 2 might return");
  assert.equal(w.open(2).code, CLOSE.full);

  w.drop(e);
  w.settle();
  w.wait(LIMITS.reserve - 1);
  w.settle();
  assert.equal(seatOf(w.open(5)), 2);
});

test("the seat abandoned longest is given away first, and an expired one counts as free", () => {
  const w = new World();
  const [a, , c, d] = [1, 2, 3, 4].map((who) => w.open(who));
  w.settle();
  w.drop(c);
  w.wait(10);
  w.drop(a);
  w.wait(10);
  w.drop(d);
  assert.equal(seatOf(w.open(5)), 3);
  w.settle();
  w.wait(LIMITS.reserve - 1);
  assert.equal(seatOf(w.open(6)), 1, "expired by now, the smallest free one");
  assert.equal(seatOf(w.open(4)), 4, "one millisecond of its reservation left");
});

test("after exactly 60 s a seat is free for anyone", () => {
  for (const [ms, seat] of [[LIMITS.reserve - 1, 3], [LIMITS.reserve, 1]]) {
    const w = new World();
    const [a] = [w.open(1), w.open(2)];
    w.settle();
    w.drop(a);
    w.wait(ms);
    assert.equal(seatOf(w.open(9)), seat);
  }
});

test("the same token takes over its old connection", () => {
  const w = new World();
  const [a, old] = [w.open(1), w.open(2)];
  w.say(old, send("kept", { keep: true }));
  [a, old].forEach(take);
  const fresh = w.open(2);
  assert.equal(old.code, CLOSE.replaced);
  assert.deepEqual(old.got, []);
  const [welcome] = take(fresh);
  assert.equal(welcome.seat, 2);
  assert.deepEqual(welcome.seats, [1, 2]);
  assert.equal(welcome.last.body, "kept");
  assert.deepEqual(take(a), [{ t: "join", seat: 2 }], "a join, no leave: others answer it with what the client missed");

  // Whatever the old socket still does is nobody's business any more.
  w.say(old, send("ghost"));
  w.drop(old);
  assert.deepEqual(take(a), []);
  w.say(fresh, send("alive"));
  assert.equal(take(a)[0].body, "alive");
});

test("everyone gets every message in one order, the sender too", () => {
  const w = new World();
  const all = [1, 2, 3].map((who) => w.open(who));
  all.forEach(take);
  for (let i = 0; i < 30; i++) w.say(all[i % 3], send(`m${i}`));
  const [first, ...rest] = all.map(take);
  assert.deepEqual(first.map(({ seq }) => seq), Array.from({ length: 30 }, (_, i) => i + 1));
  assert.deepEqual(first[4], { t: "msg", from: 2, seq: 5, now: T0, body: "m4" });
  for (const other of rest) assert.deepEqual(other, first);
});

test("`to` reaches one seat and has no place in the order", () => {
  const w = new World();
  const all = [1, 2, 3].map((who) => w.open(who));
  all.forEach(take);
  w.say(all[0], send("secret", { to: 3, keep: false }));
  w.say(all[0], send("nobody", { to: 4 }));
  w.say(all[0], send("all"));
  assert.deepEqual(all.map((socket) => take(socket).map(({ body, seq }) => [body, seq])),
    [[["all", 1]], [["all", 1]], [["secret", undefined], ["all", 1]]]);
});

test("only the newest kept message waits for newcomers", () => {
  const w = new World();
  const a = w.open(1);
  w.say(a, send("one", { keep: true }));
  w.wait(7);
  w.say(a, send("two", { keep: true }));
  w.say(a, send("chat"));
  assert.deepEqual(w.open(2).got[0].last, { t: "msg", from: 1, seq: 2, now: T0 + 7, body: "two" });
});

test("clock", () => {
  const w = new World();
  const [a, b] = [w.open(1), w.open(2)];
  [a, b].forEach(take);
  w.wait(3);
  w.say(a, clock(12.5));
  assert.deepEqual(take(a), [{ t: "clock", c: 12.5, now: T0 + 3 }]);
  assert.deepEqual(take(b), []);
});

test("exactly 16384 bytes pass, one more does not", () => {
  const fill = (bytes, filler) => {
    const frame = JSON.stringify({ t: "send", body: "a", x: "" });
    const room = bytes - Buffer.byteLength(frame);
    const wide = Math.floor(room / Buffer.byteLength(filler));
    const x = filler.repeat(wide) + "a".repeat(room - wide * Buffer.byteLength(filler));
    const data = JSON.stringify({ t: "send", body: "a", x });
    assert.equal(Buffer.byteLength(data), bytes);
    return data;
  };
  for (const filler of ["a", "番", "🎬"]) {
    const w = new World();
    const a = w.open(1);
    take(a);
    w.say(a, fill(16_384, filler));
    assert.deepEqual(take(a), [{ t: "msg", from: 1, seq: 1, now: T0, body: "a" }], "and the extra field is not passed on");
    w.say(a, fill(16_385, filler));
    assert.equal(a.code, CLOSE.malformed, filler);
  }
});

test("60 messages in any 10 s, clock included", () => {
  const w = new World();
  const [a, b] = [w.open(1), w.open(2)];
  w.say(a, clock());
  w.wait(5000);
  for (let i = 0; i < 59; i++) w.say(a, i % 2 ? clock() : send("x"));
  w.wait(4999);
  assert.equal(a.code, null);
  w.wait(1); // the first one leaves the window
  w.say(a, clock());
  assert.equal(a.code, null);
  take(b);
  w.say(a, send("one too many"));
  assert.equal(a.code, CLOSE.flood);
  assert.deepEqual(take(b), [{ t: "leave", seat: 1 }]);
  w.say(b, send("x"));
  assert.equal(b.code, null, "each connection has its own count");
  const again = w.open(1);
  w.say(again, clock());
  assert.equal(again.code, null, "also a new one in the same seat");
});

test("the window ends after exactly 10 s", () => {
  for (const [ms, code] of [[9_999, CLOSE.flood], [10_000, null]]) {
    const w = new World();
    const a = w.open(1);
    for (let i = 0; i < 60; i++) w.say(a, clock());
    w.wait(ms);
    w.say(a, clock());
    assert.equal(a.code, code, `${ms} ms`);
  }
});

test("malformed messages end the connection", () => {
  const bad = {
    "not JSON": "{", "empty": "", "null": "null", "number": "5", "array": "[]", "string": '"send"', "no type": "{}",
    "unknown type": '{"t":"welcome"}', "no body": '{"t":"send"}', "empty body": send(""), "body with a space": send("a b"),
    "padded body": send("YQ=="), "standard base64": send("a+b/"), "trailing newline": send("abc\n"),
    "body not a string": '{"t":"send","body":{"a":1}}', "keep not a boolean": send("a", { keep: 1 }),
    "keep null": send("a", { keep: null }), "to 0": send("a", { to: 0 }), "to 5": send("a", { to: 5 }),
    "to 1.5": send("a", { to: 1.5 }), "to a string": send("a", { to: "2" }), "to null": send("a", { to: null }),
    "keep and to": send("a", { keep: true, to: 2 }), "no c": '{"t":"clock"}', "c a string": '{"t":"clock","c":"1"}',
    "c infinite": '{"t":"clock","c":1e999}', "c null": '{"t":"clock","c":null}', "binary": new ArrayBuffer(8),
  };
  for (const [name, data] of Object.entries(bad)) {
    const w = new World();
    const [a, b] = [w.open(1), w.open(2)];
    [a, b].forEach(take);
    w.say(a, data);
    assert.equal(a.code, CLOSE.malformed, name);
    assert.deepEqual(take(b), [{ t: "leave", seat: 1 }], name);
  }
});

test("a peer silent for more than 90 s is let go on the next event", () => {
  const w = new World();
  const [a, b] = [w.open(1), w.open(2)];
  w.settle();
  w.wait(60_000);
  w.say(b, clock());
  w.wait(30_000);
  w.say(b, clock());
  assert.equal(a.code, null, "90 s sharp");
  w.wait(1);
  take(b);
  w.say(b, clock(9));
  assert.equal(a.code, CLOSE.silent);
  assert.deepEqual(take(b), [{ t: "leave", seat: 1 }, { t: "clock", c: 9, now: w.now }]);
});

test("a newcomer gets the seat of a dead peer, and a sleeper that speaks first keeps its own", () => {
  const w = new World();
  const all = [1, 2, 3, 4].map((who) => w.open(who));
  w.settle();
  w.wait(LIMITS.silent + 1);
  w.say(all[2], clock());
  assert.deepEqual(all.map(({ code }) => code), [CLOSE.silent, CLOSE.silent, null, CLOSE.silent]);
  assert.equal(seatOf(w.open(5)), 1);
});

test("somebody who never says a word is let go after 10 s", () => {
  const w = new World();
  const a = w.open(1);
  w.settle();
  const ghost = w.open(2);
  w.wait(10_000);
  w.say(a, clock());
  assert.equal(ghost.code, null);
  w.wait(1);
  take(a);
  w.say(a, clock(9));
  assert.equal(ghost.code, CLOSE.silent);
  assert.deepEqual(take(a), [{ t: "leave", seat: 2 }, { t: "clock", c: 9, now: w.now }]);
});

test("ghosts do not keep a guest out", () => {
  const w = new World();
  w.open(1);
  w.settle();
  for (const who of [2, 3, 4]) w.open(who);
  assert.equal(w.open(5).code, CLOSE.full);
  w.wait(10_001);
  assert.equal(seatOf(w.open(5)), 2);
});

test("a room is forgotten ten minutes after the last one left", () => {
  const w = new World();
  const a = w.open(1);
  assert.equal(w.due, T0 + LIMITS.recheck);
  w.say(a, send("kept", { keep: true }));
  w.wait(1000);
  w.drop(a);
  assert.equal(w.due, w.now + LIMITS.empty);

  w.wait(LIMITS.empty - 1);
  w.room.alarm(w.now);
  assert.notEqual(w.saved, null, "too early");
  assert.equal(w.due, w.now + 1);
  const b = w.open(2);
  assert.equal(b.got[0].last.body, "kept");
  assert.equal(w.due, w.now + LIMITS.recheck);
  w.drop(b);

  w.wait(LIMITS.empty);
  w.room.alarm(w.now);
  assert.equal(w.saved, null);
  const c = w.open(3);
  assert.deepEqual(c.got, [{ t: "welcome", seat: 1, now: w.now, seats: [1], last: null }]);
  take(c);
  w.say(c, send("x"));
  assert.equal(take(c)[0].seq, 1);
});

test("the hourly alarm leaves a living room alone and ends a dead one", () => {
  const w = new World();
  const a = w.open(1);
  w.wait(LIMITS.recheck - 1000);
  w.say(a, clock());
  w.wait(1000);
  w.room.alarm(w.now);
  assert.equal(a.code, null);
  assert.equal(w.due, w.now + LIMITS.recheck);
  w.wait(LIMITS.recheck);
  w.room.alarm(w.now); // no close event ever came
  assert.equal(a.code, CLOSE.silent);
  assert.equal(w.due, w.now + LIMITS.empty);
  w.wait(LIMITS.empty);
  w.wake();
  w.room.alarm(w.now);
  assert.equal(w.saved, null);
});

/** `{ seat, last }` of the first who comes back. */
const back = (w, who) => (({ seat, last }) => ({ seat, last: last?.body ?? null }))(w.open(who).got[0]);

test("after a crash there is nothing kept rather than something old, and seats are as before", () => {
  for (const members of [1, 2, 4]) {
    const w = new World();
    const all = Array.from({ length: members }, (_, i) => w.open(i + 1));
    w.say(all[0], keep("old"));
    const guest = members < 4 && w.open(4); // whoever joins or leaves has it stored
    if (guest) w.drop(guest);
    w.say(all.at(-1), keep("new"));
    w.sockets = [];
    w.wake();
    assert.equal(w.due, w.now + LIMITS.empty);
    assert.deepEqual(back(w, members), { seat: members, last: null });
    w.say(w.sockets[0], keep("told-again"));
    assert.equal(w.open(1).got[0].last.body, "told-again");
  }
});

test("no message makes a room write", () => {
  for (const data of [keep("x"), keep("x".repeat(LIMITS.attached + 1)), send("x"), send("x", { to: 2 }), clock(), RELAY]) {
    const w = new World();
    const a = w.open(1);
    w.rows = 0;
    for (let i = 0; i < 60; i++) {
      w.say(a, data);
      w.wait(170);
    }
    assert.deepEqual([a.code, w.rows], [null, 0], data.slice(0, 50));
  }
});

test("a drag, then sleep: the end of it is what a newcomer gets, and the order goes on", () => {
  const w = new World();
  const [a, b] = [w.open(1), w.open(2)];
  for (let i = 1; i <= 9; i++) {
    w.say(a, keep(`d${i}`));
    w.wait(250);
  }
  w.say(b, send("chat"));
  assert.deepEqual([w.saved.seq, w.saved.last], [0, null]);
  w.wake();
  assert.deepEqual(w.open(3).got[0].last, { t: "msg", from: 1, seq: 9, now: T0 + 2000, body: "d9" });
  w.say(a, send("x"));
  assert.equal(take(b).at(-1).seq, 11);
});

const HOSTS = [true, false];
const orders = (list) => (list.length ? list.flatMap((x) => orders(list.filter((y) => y !== x)).map((rest) => [x, ...rest])) : [[]]);

/** Members who all know "new", while the storage has "old". */
function full(lists, members) {
  const w = new World(lists);
  const all = Array.from({ length: members }, (_, i) => w.open(i + 1));
  w.say(all[0], keep("old"));
  const before = all.pop();
  all.push(w.open(members)); // whoever joins has it stored
  w.drop(before);
  assert.equal(w.saved.last.body, "old");
  w.wait(1000);
  w.say(all[0], keep("new"));
  return { w, all };
}

test("whoever leaves first, asleep or not, one by one or at once, the newest message stays", () => {
  for (const lists of HOSTS) for (const asleep of [true, false]) for (const members of [1, 2, 4]) {
    for (const order of orders([0, 1, 2, 3].slice(0, members))) for (let atOnce = 1; atOnce <= members; atOnce++) {
      const { w, all } = full(lists, members);
      for (const group of [order.slice(0, atOnce), ...order.slice(atOnce).map((i) => [i])]) {
        for (const i of group) w.leave(all[i]);
        if (asleep) w.wake(); // the first event is what wakes it
        for (const i of group) w.tell(all[i]);
      }
      w.wait(LIMITS.empty - 1);
      w.wake();
      assert.equal(back(w, 1).last, "new", JSON.stringify({ lists, asleep, order, atOnce }));
    }
  }
});

test("what came after a sleep is newer than what somebody who left in it still knows", () => {
  for (const [data, last] of [[keep("newest"), "newest"], [keep("x".repeat(LIMITS.attached + 1)), null]]) {
    const { w, all: [a] } = full(false, 1);
    w.leave(a);
    w.wake(); // by the request of the next one, before the close event
    const c = w.open(2);
    assert.equal(c.got[0].last, null);
    w.wait(10);
    w.say(c, data);
    w.wake();
    w.tell(a);
    w.wake();
    assert.equal(back(w, 3).last, last);
  }
});

test("a close that comes after somebody returned still brings the newest message", () => {
  const { w, all: [a] } = full(false, 1);
  w.leave(a);
  w.wake();
  const c = w.open(2);
  for (let i = 0; i < 3; i++) w.say(c, send("hello")); // further on in the order than the one who left
  w.tell(a);
  w.wake();
  const d = w.open(3);
  assert.equal(d.got[0].last.body, "new");
  w.say(c, send("x"));
  assert.equal(take(d).at(-1).body, "x"); // and `send` above looks after the order
});

test("who was put out earlier knows less than those who stayed", () => {
  const w = new World(false);
  const [a, b] = [w.open(1), w.open(2)];
  w.say(a, keep("old"));
  w.say(a, "?");
  w.wait(1000);
  w.say(b, keep("new"));
  w.leave(a);
  w.leave(b);
  w.wake();
  w.tell(a);
  assert.equal(w.saved.last, null);
  w.tell(b);
  assert.equal(back(w, 2).last, "new");
});

test("what somebody said right before he left counts if he is still listed, and else changes nothing", () => {
  for (const lists of HOSTS) for (const members of [1, 2]) for (const asleep of [true, false]) {
    for (const word of [keep("newer"), "?", RELAY]) {
      const { w, all } = full(lists, members);
      const [a] = all;
      all.forEach(take);
      w.leave(a, [word]);
      if (asleep) w.wake();
      w.arrive(a);
      w.arrive(a);
      const counts = lists && word === keep("newer");
      if (members > 1) assert.deepEqual(take(all[1]).map(({ t }) => t), counts ? ["msg", "leave"] : ["leave"]);
      assert.equal(w.asked.length, lists && word === RELAY ? 1 : 0);
      w.wake();
      assert.equal(back(w, 3).last, counts ? "newer" : "new", JSON.stringify({ lists, members, asleep, word }));
    }
  }
});

test("a late close brings nothing back into a room that was cleared, or to a seat that was taken over", () => {
  for (const lists of HOSTS) {
    const { w, all: [a] } = full(lists, 1);
    w.leave(a);
    w.wait(LIMITS.silent + 1);
    w.wake();
    w.room.alarm(w.now);
    w.wait(LIMITS.empty);
    w.room.alarm(w.now);
    assert.equal(w.saved, null);
    w.drop(w.open(2));
    w.tell(a);
    assert.equal(back(w, 3).last, null);
  }
  const { w, all: [a] } = full(false, 1);
  w.leave(a);
  w.wake();
  assert.deepEqual(back(w, 1), { seat: 1, last: null });
  w.tell(a);
  assert.equal(back(w, 2).last, null);
});

test("if the attachment is lost with the connection, there is nothing rather than something old", () => {
  for (const lists of HOSTS) {
    const { w, all: [a] } = full(lists, 1);
    w.leave(a);
    a.attachment = null;
    w.wake();
    w.tell(a);
    assert.deepEqual(back(w, 1), { seat: 1, last: null });
  }
});

test("an attachment takes the longest message and twelve questions at once", () => {
  const w = new World();
  const all = [1, 2, 3, 4].map((who) => w.open(who));
  for (let i = 0; i < LIMITS.asks; i++) {
    for (const socket of all) w.say(socket, RELAY);
    w.wait(LIMITS.relay);
  }
  for (const socket of all) w.say(socket, keep("x".repeat(LIMITS.attached)));
  w.wake();
  for (const socket of all) w.say(socket, clock());
  for (const { code, attachment: { asked, last } } of all) {
    assert.deepEqual([code, asked.length, last.body.length], [null, 12, 8_000]);
  }
});

test("a kept message too long for an attachment is gone after sleep, and nothing older takes its place", () => {
  const w = new World();
  const a = w.open(1);
  const long = "x".repeat(LIMITS.attached + 1);
  w.say(a, keep("x".repeat(LIMITS.attached)));
  w.wake();
  assert.equal(back(w, 2).last.length, LIMITS.attached);
  w.say(a, keep(long));
  assert.equal(back(w, 3).last, long);
  w.wake();
  assert.equal(back(w, 4).last, null);
});

test("a connection that ended keeps nothing alive in a room that was cleared", () => {
  const w = new World();
  const a = w.open(1);
  w.say(a, keep("old"));
  w.say(a, "?"); // expelled, but he never answers the close
  w.wait(LIMITS.empty);
  w.room.alarm(w.now);
  assert.equal(w.saved, null);
  w.wake();
  assert.equal(back(w, 2).last, null);
});

test("a peer the host dropped before its close event does not break the room", () => {
  const w = new World(false);
  const [a, b] = [w.open(1), w.open(2)];
  w.leave(a);
  take(b);
  w.say(b, clock());
  assert.deepEqual(take(b).map(({ t }) => t), ["leave", "clock"]);
  w.tell(a);
  assert.deepEqual(take(b), []);
});

test("the relay's answer goes to the asker alone, and nothing waits for it", () => {
  const w = new World();
  const [a, b] = [w.open(1), w.open(2)];
  [a, b].forEach(take);
  w.say(a, RELAY);
  assert.deepEqual(w.asked, [a]);
  w.say(b, send("pause", { keep: true }));
  assert.equal(take(a)[0].body, "pause");
  const relay = { urls: ["turn:x"], username: "u", credential: "c", expires: 5 };
  w.room.relay(w.asked[0], relay);
  assert.deepEqual(take(a), [{ t: "relay", relay }]);
  assert.deepEqual(take(b).map(({ t }) => t), ["msg"]);
  w.say(b, RELAY);
  w.room.relay(b, null);
  assert.deepEqual(take(b), [{ t: "relay", relay: null }]);
});

test("a seat asks for the relay every 5 s at most, and is told no at once in between", () => {
  const w = new World();
  const a = w.open(1);
  take(a);
  w.say(a, RELAY);
  w.wait(4999);
  w.say(a, RELAY);
  assert.deepEqual(take(a), [{ t: "relay", relay: null }]);
  assert.equal(w.asked.length, 1);
  w.wait(1);
  w.say(a, RELAY);
  assert.deepEqual(take(a), []);
  assert.equal(w.asked.length, 2);
  const b = w.open(2);
  w.say(b, RELAY);
  assert.equal(w.asked.length, 3, "each seat for itself");
  for (let i = 0; i < 57; i++) w.say(a, RELAY);
  assert.equal(a.code, null);
  w.say(a, RELAY);
  assert.equal(a.code, CLOSE.flood, "they count as messages");
});

test("twelve questions an hour for a connection, also across sleep", () => {
  const w = new World();
  const a = w.open(1);
  for (let i = 0; i < 20; i++) {
    w.say(a, RELAY);
    w.wait(60_000);
    w.wake();
  }
  assert.equal(w.asked.length, 12);
  assert.deepEqual(take(a).at(-1), { t: "relay", relay: null });
  for (let i = 0; i < 40; i++) {
    w.wait(60_000);
    w.say(a, clock());
  }
  w.say(a, RELAY);
  assert.equal(w.asked.length, 13, "the first one is an hour old");
});

test("an answer for somebody who left or was replaced is thrown away", () => {
  const w = new World();
  const [a, b] = [w.open(1), w.open(2)];
  w.say(a, RELAY);
  w.say(b, RELAY);
  const again = w.open(1);
  w.drop(b);
  const next = w.open(3);
  [a, b, again, next].forEach(take);
  for (const socket of w.asked) w.room.relay(socket, { credential: "c" });
  for (const socket of [a, b, again, next]) assert.deepEqual(take(socket), []);
});

const SEEDS = Number(process.env.WATCH_SEEDS ?? 400);

/** Random choices, the same ones for the same seed (mulberry32). */
function dice(seed) {
  let s = seed;
  const random = () => {
    s = (s + 0x6d2b79f5) | 0;
    let t = Math.imul(s ^ (s >>> 15), 1 | s);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 2 ** 32;
  };
  return { random, pick: (list) => list[Math.floor(random() * list.length)] };
}

const PAUSES = [200, 200, 1000, 1000, 5000, 20_000, 40_000, 61_000]; // slow enough for the rate counters, which sleep resets

test("sleeping between any two events changes nothing", () => {
  const seen = new Set();
  for (const lists of HOSTS) for (let seed = 1; seed <= SEEDS; seed++) {
    const { random, pick } = dice(seed);
    const worlds = [new World(lists), new World(lists)];
    const [awake, sleepy] = worlds;
    let asleep = true; // not while a close event is on its way

    for (let step = 0; step < 150; step++) {
      const ms = pick([...PAUSES, random() < 0.2 ? 11 * 60_000 : 200]);
      for (const w of worlds) w.wait(ms);
      assert.equal(sleepy.due, awake.due);
      const here = (w) => w.sockets.filter(({ gone }) => !gone);
      // If all left in its sleep and are not listed, the room has to hear one of them first. The next test has the rest.
      const deaf = asleep && !lists && awake.closing.some(({ code }) => code === null) && here(awake).every(({ code }) => code !== null);
      const late = (w) => w.closing.filter(({ code }) => !deaf || code === null);
      const kind = deaf ? "tell"
        : awake.due !== null && awake.due <= awake.now ? "alarm"
        : awake.closing.length && random() < 0.4 ? "tell"
        : pick(["open", "open", "leave", "clock", "clock", "clock", "send", "send", "keep", "keep", "to", "bad", "relay", "relay", "answer"]);
      const at = Math.floor(random() * (kind === "tell" ? late : here)(awake).length);
      const many = pick([1, 1, 2, 4]);
      const who = Math.ceil(random() * 6);
      const seat = Math.ceil(random() * 4);
      const asked = Math.floor(random() * awake.asked.length);
      const words = pick([[], [], [keep(`last${step}`)], [clock(step), send(`last${step}`)], ["?"], [RELAY, keep(`last${step}`)]]);
      const says = !["open", "alarm", "tell", "leave", "answer"].includes(kind);
      if (kind === "answer" ? !awake.asked.length : (says || kind === "leave") && !here(awake).length) continue;
      // Neither an answer nor a word of somebody put out makes a room look who is still there, but waking up does.
      if (awake.closing.length && (kind === "answer" || (says && here(awake)[at].code !== null))) continue;
      if (asleep && kind !== "leave") sleepy.wake();
      for (const w of worlds) {
        const socket = here(w)[at];
        if (kind === "alarm") {
          w.due = null;
          w.room.alarm(w.now);
        } else if (kind === "open") {
          const comer = w.open(who);
          // Closes that wake a room bring back `seq` only along with a kept message. Nobody could tell without one.
          if (!lists && comer.got[0]?.last === null) w.say(comer, keep(`first${step}`));
        } else if (kind === "leave") here(w).slice(at, at + many).forEach((x) => w.leave(x, x.code === null ? words : []));
        else if (kind === "tell") {
          const closing = late(w)[at];
          // A last word that wakes the room comes from somebody it has just put out, so only his close makes it look around.
          while (w.arrive(closing) !== undefined && asleep && !lists);
        } else if (kind === "clock") w.say(socket, clock(step));
        else if (kind === "bad") w.say(socket, "?");
        else if (kind === "relay") w.say(socket, RELAY);
        else if (kind === "answer") w.room.relay(w.asked[asked], { step });
        else w.say(socket, send(`${kind}${step}`, { send: {}, keep: { keep: true }, to: { to: seat } }[kind]));
      }
      if (kind !== "leave") asleep = !awake.closing.length;
      const where = `${lists ? "" : "not "}listed, seed ${seed}, step ${step}, ${kind}`;
      // Several who are not listed leave all at once, in the order of the seats or of the events, so somebody who is put
      // out in the same moment may still hear of it or not.
      const told = ({ log }) => {
        const out = new Set(log.filter(([, what]) => typeof what === "number").map(([name]) => name));
        return log.filter(([name, what]) => typeof what === "number" || !out.has(name)).map((entry) => entry.join()).sort();
      };
      const [mine, other] = lists ? [sleepy.log, awake.log] : [told(sleepy), told(awake)];
      assert.deepEqual(mine, other, where);
      assert.deepEqual(sleepy.saved, awake.saved, where);
      assert.deepEqual(sleepy.sockets.map((x) => x.attachment), awake.sockets.map((x) => x.attachment), where);
      for (const [, what] of awake.log) seen.add(typeof what === "number" && what < 5000 ? what : typeof what);
      seen.add(deaf ? "deaf" : kind);
      if (awake.log.some(([what]) => what === "clear")) seen.add("clear");
      for (const w of worlds) w.log.length = 0;
    }
  }
  // The walk has to have been everywhere for its silence to mean something.
  for (const what of ["alarm", "clear", "relay", "answer", "tell", "deaf", CLOSE.full, CLOSE.replaced, CLOSE.silent, CLOSE.malformed]) {
    assert.ok(seen.has(what), `never happened: ${what}`);
  }
});

test("the kept message is the newest or none, never an older one", () => {
  const seen = new Set();
  const here = (w) => w.sockets.filter(({ code, gone }) => code === null && !gone);
  /** What the room would still know if it slept now and everybody left, after those who are already gone. */
  const known = (w) => {
    const copy = Object.assign(new World(w.lists), { now: w.now, saved: structuredClone(w.saved) });
    const twins = new Map([...w.sockets, ...w.closing].map((x) => [x, { attachment: x.attachment, send() {}, close() {} }]));
    for (const list of ["sockets", "closing"]) copy[list] = w[list].map((x) => twins.get(x));
    copy.wake();
    for (const socket of copy.closing) copy.tell(socket);
    for (const socket of copy.sockets) copy.drop(socket);
    return copy.saved?.last?.body ?? null;
  };
  for (const lists of HOSTS) for (let seed = 1; seed <= SEEDS; seed++) {
    const { random, pick } = dice(seed);
    const w = new World(lists);
    let newest = null;
    let long = false; // the newest one does not fit into an attachment
    // Woken with nobody listed: those who know the newest one, as long as none of them was heard.
    let knowing = null;
    let joined = false; // somebody came meanwhile, maybe to the seat of one of them
    let asleep = true;
    for (let step = 0; step < 150; step++) {
      const where = `${lists ? "" : "not "}listed, seed ${seed}, step ${step}`;
      const check = (last, sure) => {
        const fine = last === newest || (last === null && (long || (knowing && !sure)));
        assert.ok(fine, `${where}: ${last?.slice(0, 9)}, not ${newest?.slice(0, 9)}`);
      };
      w.wait(pick([...PAUSES, random() < 0.2 ? 11 * 60_000 : 200]));
      const kind = w.due !== null && w.due <= w.now ? "alarm"
        : w.closing.length && random() < 0.4 ? "tell"
        : pick(["open", "open", "leave", "clock", "send", "keep", "keep", "keep", "long", "sleep", "sleep", "crash"]);
      if (kind === "sleep") asleep = true;
      else if (kind === "leave") {
        const all = w.sockets.filter(({ gone }) => !gone);
        const at = Math.floor(random() * all.length);
        const words = pick([[], [], [keep(`w${step}`)], [clock(), keep(`w${step}`)], ["?"], [send("x"), RELAY]]);
        for (const socket of all.slice(at, at + pick([1, 1, 2, 4]))) w.leave(socket, words);
      } else if (kind === "crash") {
        const cut = Object.values(w.saved?.seats ?? {}).some(({ left }) => left === null);
        seen.add(cut ? "cut" : newest && "kept through a crash");
        w.sockets = [];
        w.closing = [];
        if (cut || knowing) newest = null;
        knowing = null;
        asleep = true;
      } else {
        if (asleep) {
          const { seats = {} } = w.saved ?? {};
          const seated = w.closing.filter(({ attachment: { seat, id } }) => seats[seat]?.id === id && seats[seat].left === null);
          w.wake();
          asleep = false;
          if (!lists && !knowing && seated.length && !here(w).length) {
            [knowing, joined] = [new Set(seated), false];
            seen.add(seated.length < w.closing.length ? "deaf, with others who had left earlier" : "deaf");
          }
        }
        if (kind === "alarm") {
          w.due = null;
          w.room.alarm(w.now);
          if (!w.saved) [newest, knowing] = [null, null];
        } else if (kind === "open") {
          const [welcome] = w.open(Math.ceil(random() * 6)).got;
          if (welcome) {
            const last = welcome.last?.body ?? null;
            assert.ok(last === newest || (last === null && (long || knowing)), `${where}: welcome with ${last}, not ${newest}`);
            if (knowing) joined = true;
          }
        } else if (kind === "tell") {
          const socket = pick(w.closing);
          const word = w.arrive(socket);
          if (lists && socket.code === null && word?.includes("keep")) [newest, long] = [JSON.parse(word).body, false];
          if (word === undefined && knowing?.has(socket) && !joined) knowing = null;
          // Whoever joined may have the seat of the one who knew it. Then it is lost when the last one was heard.
          if (knowing && joined && (here(w)[0]?.attachment ?? w.saved).last?.body === newest) {
            knowing = null;
            if (newest) seen.add("heard after a join");
          }
          if (knowing && !w.closing.some((x) => knowing.has(x))) {
            if (newest && !long) seen.add("lost to a join");
            [newest, knowing] = [null, null];
          }
        } else if (here(w).length) {
          const socket = pick(here(w));
          const body = `k${step}`.padEnd(kind === "long" ? LIMITS.attached + 1 : 0, "x");
          w.say(socket, { clock: clock(), send: send("x") }[kind] ?? keep(body));
          if (["keep", "long"].includes(kind) && socket.code === null) {
            if (knowing && w.closing.length) seen.add("newer than those who left");
            [newest, long, knowing] = [body, kind === "long", null];
          }
        }
      }
      const [peer] = here(w);
      if (peer) check(peer.attachment.last?.body ?? null);
      else if (Object.values(w.saved?.seats ?? {}).every(({ left }) => left !== null)) check(w.saved?.last?.body ?? null);
      const last = known(w);
      check(last, !joined);
      if (newest) seen.add(last ? "newest" : "too long");
    }
  }
  for (const what of ["newest", "too long", "cut", "kept through a crash", "deaf", "deaf, with others who had left earlier", "heard after a join",
    "lost to a join", "newer than those who left"]) {
    assert.ok(seen.has(what), `never happened: ${what}`);
  }
});
