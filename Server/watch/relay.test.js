import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import test from "node:test";
import { cloudflare, Desk, isTurn, keysOf, networksOf, readUsage, RELAY } from "./relay.js";

const T0 = Date.UTC(2026, 11, 24, 12);
const SECOND = 1000, MINUTE = 60 * SECOND, HOUR = 60 * MINUTE, DAY = 24 * HOUR, GB = 1e9;
const TURN = "turn:relay.example:3478?transport=udp";

/** Cloudflare as a desk sees it, with virtual time. What the tests say about it is `used`: bytes by user name. */
class World {
  now = T0;
  saved = null;
  due = null;
  alarms = 0;
  used = new Map();
  valid = new Map(); // user name -> end
  asked = 0;
  minted = 0;
  revoked = [];
  stuck = new Set(); // user names that cannot be revoked
  revoking = 0;
  mostAtOnce = 0;
  other = 0; // traffic of the account that no credential here explains
  during = { usage: null, mint: null, revoke: null }; // what happens while an answer is on its way
  broken = { usage: false, mint: false, revoke: false, save: false, alarm: false };
  rebuild = false;

  constructor(state = null, { counted = true, limit = RELAY.limit } = {}) {
    this.saved = state;
    this.host = {
      now: () => this.now,
      save: (saved) => {
        if (this.broken.save) throw new Error("save");
        this.saved = structuredClone(saved);
      },
      clear: () => (this.saved = null),
      alarm: (at) => {
        if (this.broken.alarm) throw new Error("alarm");
        this.due = at;
        this.alarms++;
      },
      mint: async (ms) => {
        assert.ok(ms > 0);
        await this.during.mint?.();
        if (this.broken.mint) throw new Error("mint");
        const username = `user-${++this.minted}`;
        this.valid.set(username, this.now + RELAY.life);
        return { urls: [TURN], username, credential: `password-${this.minted}` };
      },
    };
    if (counted) {
      Object.assign(this.host, {
        limit,
        usage: async () => {
          this.asked++;
          await this.during.usage?.();
          if (this.broken.usage) throw new Error("usage");
          const total = this.other + [...this.used.values()].reduce((a, b) => a + b, 0);
          return { total, day: this.today ?? 0, users: new Map(this.used) };
        },
        revoke: async (username) => {
          this.mostAtOnce = Math.max(this.mostAtOnce, ++this.revoking);
          try {
            await this.during.revoke?.();
          } finally {
            this.revoking--;
          }
          if (this.broken.revoke || this.stuck.has(username)) return false;
          this.revoked.push(username);
          this.valid.delete(username);
          return true;
        },
      });
    }
    this.wake();
  }

  /** A new desk from what was stored, as after sleep or a crash. */
  wake() {
    this.desk = new Desk(this.host, structuredClone(this.saved));
  }

  async issue(who = "1", room = who, address = room, network) {
    const answer = await this.desk.issue([`m:${who}`, `r:${room}`, `a:${address}`, ...(network ? [`n:${network}`] : [])]);
    if (this.rebuild) this.wake();
    return answer;
  }

  /** Lets time pass, with the alarms that fall into it. */
  async wait(ms) {
    const end = this.now + ms;
    while (this.due !== null && this.due <= end) {
      this.now = Math.max(this.now, this.due);
      this.due = null;
      try {
        await this.desk.tick();
      } catch {
        this.due = this.now + MINUTE; // as worker.js does
      }
      if (this.rebuild) this.wake();
    }
    this.now = Math.max(this.now, end);
  }
}

for (const rebuild of [false, true]) {
  const check = (name, run) => test(rebuild ? `${name}, restarted after every event` : name, () => run((...options) => {
    const w = new World(...options);
    w.rebuild = rebuild;
    return w;
  }));

  check("a credential for half an hour, and nothing left behind after an hour", async (make) => {
    const w = make();
    const answer = await w.issue();
    assert.deepEqual(answer, { urls: [TURN], username: "user-1", credential: "password-1", expires: T0 + 30 * MINUTE });
    assert.equal(w.due, T0 + MINUTE);
    assert.ok(!JSON.stringify(w.saved).includes("password"), "the password is not stored");
    await w.wait(30 * MINUTE);
    const { asked } = w;
    assert.ok(asked >= 29 && asked <= 31, `${asked} questions in half an hour`);
    await w.wait(30 * MINUTE);
    assert.equal(w.saved, null);
    assert.equal(w.due, null);
    await w.wait(DAY);
    assert.ok(w.asked <= asked + 3, "nobody asks without credentials");
    assert.deepEqual(w.revoked, []);
  });

  check("6 for a member, 24 for a room, 24 for an address, 48 for an IPv6 /48, each for exactly an hour", async (make) => {
    for (const [limit, ask] of [
      [6, (w, i) => w.issue("same", `room${i}`)],
      [24, (w, i) => w.issue(`${i}`, "same", `address${i}`)],
      [24, (w, i) => w.issue(`${i}`, `room${i}`, "same")],
      [48, (w, i) => w.issue(`${i}`, `room${i}`, `address${i}`, "same")],
    ]) {
      const w = make();
      for (let i = 0; i < limit; i++) assert.ok(await ask(w, i), `${i + 1} of ${limit}`);
      assert.equal(await ask(w, 100), null, `${limit + 1}`);
      assert.equal(w.minted, limit);
      await w.wait(HOUR - 1);
      assert.equal(await ask(w, 101), null, `still ${limit}`);
      await w.wait(1);
      assert.ok(await ask(w, 102), "an hour later");
    }
  });

  check("four in one flat renew for three hours, one of them with a new token in between, and nobody is refused", async (make) => {
    const w = make();
    const members = ["a", "b", "c", "d"];
    const ask = async (who) => assert.ok(await w.issue(who, "room", "home", "area"), `${who} after ${(w.now - T0) / MINUTE} minutes`);
    for (let time = 0; time <= 3 * HOUR; time += 26 * MINUTE) {
      for (const who of members) await ask(who);
      if (time === 52 * MINUTE) await ask((members[3] = "d again"));
      await w.wait(26 * MINUTE);
    }
  });

  check("200 at a time", async (make) => {
    const w = make();
    for (let i = 0; i < 200; i++) assert.ok(await w.issue(`${i}`));
    assert.equal(await w.issue("one more"), null);
    await w.wait(30 * MINUTE - 1);
    assert.equal(await w.issue("one more"), null);
    await w.wait(1);
    assert.ok(await w.issue("one more"));
  });

  check("800 GB: just below, reached, reached while a credential is made", async (make) => {
    let w = make();
    w.other = 800 * GB - 1;
    assert.ok(await w.issue());

    w = make();
    w.other = 800 * GB;
    assert.equal(await w.issue(), null);
    assert.equal(w.minted, 0);

    w = make();
    assert.ok(await w.issue("before"));
    await w.wait(90 * SECOND);
    w.during.mint = async () => {
      w.during.mint = null;
      w.other = 800 * GB;
      w.now += SECOND;
      await w.desk.tick();
    };
    assert.equal(await w.issue("meanwhile"), null);
    await w.wait(0);
    assert.deepEqual(w.revoked.sort(), ["user-1", "user-2"]);
    assert.equal(w.valid.size, 0);
    assert.equal(await w.issue("after"), null);
  });

  check("one day may use a twentieth, then nobody new gets in, and at twice as much all are out", async (make) => {
    const w = make();
    assert.ok(await w.issue("a"));
    w.today = 40 * GB - 1;
    await w.wait(2 * MINUTE);
    assert.ok(await w.issue("b"));
    w.today = 40 * GB;
    await w.wait(2 * MINUTE);
    assert.equal(await w.issue("c"), null);
    assert.deepEqual(w.revoked, []);
    w.today = 80 * GB - 1;
    await w.wait(2 * MINUTE);
    assert.deepEqual(w.revoked, []);
    w.today = 80 * GB;
    await w.wait(2 * MINUTE);
    assert.deepEqual(w.revoked.sort(), ["user-1", "user-2"]);
  });

  check("within a date the figures do not fall, whatever a later answer says", async (make) => {
    let w = make();
    w.today = 40 * GB;
    assert.equal(await w.issue(), null);
    w.today = 0;
    await w.wait(3 * MINUTE);
    assert.equal(await w.issue(), null, "the day");

    w = make();
    assert.ok(await w.issue("a"));
    w.other = 800 * GB;
    await w.wait(MINUTE);
    assert.deepEqual(w.revoked, ["user-1"]);
    w.other = 0;
    await w.wait(5 * MINUTE);
    assert.equal(await w.issue("b"), null);
    await w.wait(11 * HOUR); // everything else is forgotten by now
    assert.equal(await w.issue("b"), null);
    await w.wait(HOUR); // past midnight
    assert.equal(w.saved, null);
    assert.ok(await w.issue("b"));
  });

  check("a limit of 0 revokes everything at the next look, even without a figure", async (make) => {
    const w = make();
    await w.issue("a");
    w.host.limit = 0;
    w.broken.usage = true;
    await w.wait(MINUTE);
    assert.deepEqual(w.revoked, ["user-1"]);
    w.broken.usage = false;
    await w.wait(MINUTE);
    assert.equal(await w.issue("b"), null);
  });

  check("no figure, no credential; and no hammering", async (make) => {
    const w = make();
    w.broken.usage = true;
    assert.equal(await w.issue(), null);
    if (!rebuild) {
      assert.equal(await w.issue(), null);
      assert.equal(w.asked, 1);
    }
    w.broken.usage = false;
    await w.wait(10 * SECOND);
    assert.ok(await w.issue(), "failures are not counted against the member");
  });

  check("a figure serves for two minutes", async (make) => {
    const w = make(null);
    assert.ok(await w.issue("a"));
    w.due = null; // as if the alarm were late
    await w.wait(2 * MINUTE);
    assert.ok(await w.issue("b"));
    assert.equal(w.asked, 1);
    w.due = null;
    await w.wait(1);
    w.broken.usage = true;
    assert.equal(await w.issue("c"), null);
    assert.equal(w.asked, 2);
  });

  check("5 minutes without a figure revoke everything", async (make) => {
    const w = make();
    await w.issue("a");
    await w.issue("b");
    w.broken.usage = true;
    await w.wait(5 * MINUTE - 1);
    assert.deepEqual(w.revoked, []);
    await w.wait(1);
    assert.deepEqual(w.revoked.sort(), ["user-1", "user-2"]);
  });

  check("a revocation that fails is tried again every minute", async (make) => {
    const w = make();
    await w.issue();
    w.other = 900 * GB;
    w.broken.revoke = true;
    const { alarms } = w;
    await w.wait(10 * MINUTE);
    assert.deepEqual(w.revoked, []);
    assert.ok(w.alarms - alarms <= 11, `${w.alarms - alarms} alarms in ten minutes`);
    w.broken.revoke = false;
    await w.wait(MINUTE);
    assert.deepEqual(w.revoked, ["user-1"]);
    await w.wait(5 * MINUTE);
    assert.deepEqual(w.revoked, ["user-1"], "once is enough");
  });

  check("more than 1 GB on one credential: member, room and address get nothing for 24 hours", async (make) => {
    const w = make();
    await w.issue("bad", "room", "home", "area");
    await w.issue("friend", "room", "elsewhere");
    await w.issue("bad2", "other", "home", "area");
    w.used.set("user-1", GB);
    await w.wait(2 * MINUTE);
    assert.deepEqual(w.revoked, [], "exactly 1 GB is allowed");
    w.used.set("user-1", GB + 1);
    await w.wait(MINUTE);
    assert.deepEqual(w.revoked.sort(), ["user-1", "user-3"], "the same address is the same person");
    const begun = w.now;
    const tries = [["bad", "x", "y"], ["x", "room", "y"], ["x", "y", "home"]];
    for (const [i, at] of tries.entries()) assert.equal(await w.issue(...at), null, `${i}`);
    assert.ok(await w.issue("neighbour", "n", "next door", "area"), "the rest of the /48 is not punished");
    await w.wait(begun + DAY - w.now - 1);
    for (const at of tries) assert.equal(await w.issue(...at), null);
    await w.wait(1);
    for (const at of tries) assert.ok(await w.issue(...at));
  });

  check("3 GB a day for an address, however well spread", async (make) => {
    const w = make();
    let given = 0;
    for (let hour = 0; hour < 22; hour++) {
      for (let i = 0; i < 24; i++) if (await w.issue(`${hour}-${i}`, `${hour}-${i}`, "home")) w.used.set(`user-${++given}`, 0.9 * GB);
      await w.wait(HOUR + 3 * MINUTE);
    }
    const total = [...w.used.values()].reduce((a, b) => a + b, 0);
    // The first hour is over before anybody can add it up.
    assert.ok(total <= 24 * GB, `${total / GB} GB`);
    assert.equal(given, 24);
  });

  check("what an address uses is added up to the byte, over 24 hours, with what shows up late", async (make) => {
    const w = make();
    for (const who of ["a", "b", "c"]) await w.issue(who, who, "home", "area");
    w.used.set("user-1", GB).set("user-2", GB);
    await w.wait(31 * MINUTE);
    w.used.set("user-3", GB - 1); // its credential ended a minute ago
    await w.wait(10 * HOUR);
    assert.ok(await w.issue("d", "d", "home", "area"), "one byte below 3 GB");
    await w.wait(MINUTE);
    assert.deepEqual(w.revoked, []);
    w.used.set("user-4", 1);
    await w.wait(MINUTE);
    assert.deepEqual(w.revoked, ["user-4"]);
    assert.equal(await w.issue("e", "e", "home", "area"), null);
    assert.ok(await w.issue("f", "f", "next door", "area"), "the /48 has 12 GB");
    await w.wait(DAY);
    assert.ok(await w.issue("e", "e", "home", "area"));
  });

  check("digests are deleted when they no longer count", async (make) => {
    const w = make();
    await w.issue("quiet", "quiet", "quiet");
    await w.issue("bad", "room", "home");
    w.used.set("user-2", 2 * GB);
    await w.wait(HOUR + 3 * MINUTE);
    assert.ok(!JSON.stringify(w.saved).includes("quiet"));
    assert.ok(JSON.stringify(w.saved).includes("home"));
    const { alarms, asked } = w;
    await w.wait(DAY);
    assert.equal(w.saved, null);
    assert.equal(w.due, null);
    assert.equal(w.asked, asked);
    assert.ok(w.alarms - alarms <= 3, `${w.alarms - alarms} alarms to forget`);
  });

  check("a stream of requests does not put the check off", async (make) => {
    const w = make();
    for (let i = 0; i < 60; i++) {
      await w.issue(`${i}`);
      await w.wait(20 * SECOND);
    }
    assert.ok(w.asked >= 19, `${w.asked} questions in 20 minutes`);
  });

  check("without a count of the usage only the counts hold", async (make) => {
    const w = make(null, { counted: false });
    for (let i = 0; i < 6; i++) assert.ok(await w.issue("same", `${i}`));
    assert.equal(await w.issue("same", "7"), null);
    await w.wait(HOUR + 3 * MINUTE);
    assert.equal(w.saved, null);
    assert.ok(await w.issue("same", "7"));
  });
}

test("everybody who asks at once is counted, and one question is enough for all", async () => {
  const w = new World();
  w.during.usage = w.during.mint = () => new Promise(setImmediate);
  const answers = await Promise.all(Array.from({ length: 30 }, (_, i) => w.issue(`${i}`, `${i}`, "home")));
  assert.equal(answers.filter(Boolean).length, 24);
  assert.equal(w.asked, 1);
  assert.equal(w.minted, 24);
});

test("two who want the last of the 200 places at once", async () => {
  const w = new World();
  for (let i = 0; i < 199; i++) assert.ok(await w.issue(`${i}`));
  const answers = await Promise.all([w.issue("a"), w.issue("b")]);
  assert.equal(answers.filter(Boolean).length, 1);
  assert.equal(w.minted, 200);
});

test("an answer that would come too late is not given, and what was made for it is revoked", async () => {
  const w = new World();
  w.during.usage = () => void (w.now += 2600);
  assert.equal(await w.issue(), null, "too little time left to make one");
  assert.equal(w.minted, 0);
  w.during.usage = null;
  assert.ok(await w.issue(), "the figure is known now");
  w.during.mint = () => void (w.now += 3501);
  assert.equal(await w.issue("slow"), null);
  await w.wait(0);
  assert.deepEqual(w.revoked, ["user-2"]);
});

test("nothing that fails gets out, and none of it blocks the next try", async () => {
  const w = new World();
  w.broken.mint = true;
  for (let i = 0; i < 8; i++) assert.equal(await w.issue(), null);
  w.broken.mint = false;
  assert.ok(await w.issue());
  w.broken.usage = w.broken.revoke = true;
  await w.wait(HOUR + 5 * MINUTE);
  assert.equal(w.saved, null);
});

test("a lost alarm is set again", async () => {
  const w = new World();
  await w.issue("a");
  w.due = null; // the runtime gave up on it
  await w.wait(3 * MINUTE);
  await w.issue("b");
  assert.equal(w.due, w.now + MINUTE);
});

test("many revocations: six at a time, 45 by one alarm, the heaviest first, and the next alarm a second later", async () => {
  const w = new World();
  const names = [];
  for (let i = 1; i <= 200; i++) {
    names.unshift((await w.issue(`${i}`)).username);
    w.used.set(`user-${i}`, i * 1e6);
  }
  w.other = 800 * GB;
  await w.wait(MINUTE);
  assert.deepEqual(w.revoked, names.slice(0, 45));
  assert.equal(w.mostAtOnce, 6);
  assert.equal(w.due, w.now + SECOND);
  await w.wait(4 * SECOND);
  assert.deepEqual(w.revoked, names);
});

test("revocations that fail do not keep the others waiting", async () => {
  const w = new World();
  for (let i = 1; i <= 100; i++) {
    await w.issue(`${i}`);
    if (i <= 50) continue;
    w.stuck.add(`user-${i}`);
    w.used.set(`user-${i}`, 1e6);
  }
  w.other = 800 * GB;
  await w.wait(MINUTE);
  assert.deepEqual(w.revoked, []);
  assert.equal(w.due, w.now + MINUTE, "no hammering when nothing works");
  await w.wait(MINUTE + 5 * SECOND);
  assert.equal(w.revoked.length, 50);
});

test("storage that fails keeps nothing from being revoked, and nothing new is given away", async () => {
  let w = new World();
  for (let i = 0; i < 60; i++) await w.issue(`${i}`);
  w.other = 800 * GB;
  w.broken.save = true;
  await w.wait(MINUTE + 5 * SECOND);
  assert.equal(w.valid.size, 0);

  w = new World();
  await w.issue("a");
  w.broken.save = w.broken.usage = true;
  await w.wait(5 * MINUTE);
  assert.deepEqual(w.revoked, ["user-1"], "nor without a figure");

  w = new World();
  w.broken.save = true;
  assert.equal(await w.issue("a"), null);
  await w.wait(0);
  assert.deepEqual(w.revoked, ["user-1"], "made, but not remembered");
});

test("without a next alarm nothing goes on", async () => {
  let w = new World();
  await w.issue("a");
  await w.issue("b");
  w.broken.alarm = true;
  await w.wait(MINUTE);
  assert.deepEqual(w.revoked, ["user-1", "user-2"]);

  w = new World();
  w.broken.alarm = true;
  assert.equal(await w.issue("a"), null);
  w.broken.alarm = false;
  assert.ok(await w.issue("b"));
  assert.equal(w.due, w.now + MINUTE, "the failed one is not taken for set");
});

test("nothing is cleared while a credential is being made", async () => {
  const w = new World();
  await w.issue("a");
  await w.wait(HOUR - SECOND);
  w.during.mint = async () => {
    w.during.mint = null;
    w.now += SECOND; // the last count expires
    await w.desk.tick();
  };
  assert.ok(await w.issue("b"));
  assert.deepEqual(w.saved.credentials.map(({ username }) => username), ["user-2"]);
  assert.ok(w.due <= w.now + MINUTE);
});

test("a member blocked while his credential is being made does not get it", async () => {
  const w = new World();
  await w.issue("bad", "room", "home");
  await w.wait(90 * SECOND);
  w.during.mint = async () => {
    w.during.mint = null;
    w.used.set("user-1", 2 * GB);
    w.now += SECOND;
    await w.desk.tick();
  };
  assert.equal(await w.issue("bad", "elsewhere", "away"), null);
  await w.wait(0);
  assert.deepEqual(w.revoked, ["user-1", "user-2"]);
});

/**
 * A stranger who knows all rules: `places` addresses in networks of `each`, `speed` bytes a second for all of them
 * together, never more than `share` on one credential if he can help it. Traffic shows up 30 seconds late.
 */
async function attack({ places, each = 1, speed, share, days }) {
  const w = new World();
  w.now = Date.UTC(2026, 11, 25); // days begin at midnight
  const real = new Map(), late = [];
  const sum = () => [...real.values()].reduce((a, b) => a + b, 0);
  let count = 0, dayStart = 0, honest = 0, date, today;
  w.during.usage = () => void (w.today = Math.floor(w.now / DAY) === date ? today : 0);
  const step = 30 * SECOND;
  let next = 0;
  for (let time = 0; time < days * DAY; time += step) {
    if (time % DAY === 0) [dayStart, date, today] = [sum(), Math.floor(w.now / DAY), 0];
    // Asks wherever there is still something to get.
    for (let i = 0; i < 4 * places && next <= time; i++) {
      const place = count % places;
      const answer = await w.issue(`${count}`, `${count}`, `a${place}`, each > 1 ? `n${Math.floor(place / each)}` : undefined);
      count++;
      if (answer) real.set(answer.username, 0);
      else if (i >= places) next = time + 5 * MINUTE;
    }
    const open = [...w.valid.keys()].filter((name) => real.get(name) < share && w.valid.get(name) > w.now);
    for (const name of open) real.set(name, Math.min(share, real.get(name) + (speed * step) / SECOND / open.length));
    late.push(new Map(real));
    if (late.length > 2) late.shift();
    w.used = late[0];
    today = Math.max(0, [...late[0].values()].reduce((a, b) => a + b, 0) - dayStart);
    if (time % DAY === DAY / 2 && (await w.issue(`honest${time}`, `honest${time}`, `honest${time}`))) honest++;
    await w.wait(step);
    for (const [name, end] of w.valid) if (end <= w.now) w.valid.delete(name);
  }
  return { total: sum() / GB, honest };
}

test("one stranger with one address", async () => {
  for (const share of [0.99 * GB, 50 * GB]) {
    const { total } = await attack({ places: 1, speed: 125e6, share, days: 2 });
    assert.ok(total < 40, `${total.toFixed(1)} GB in two days`);
  }
});

test("one stranger with a whole IPv6 /48 cannot use up the month, nor keep others out every day", async () => {
  const { total, honest } = await attack({ places: 60, each: 60, speed: 125e6, share: 0.99 * GB, days: 3 });
  assert.ok(total < 100, `${total.toFixed(1)} GB in three days`);
  assert.equal(honest, 3);
});

test("a crowd of addresses at 10 Gbit/s stays below 250 GB a day", async () => {
  const { total } = await attack({ places: 300, speed: 1.25e9, share: 50 * GB, days: 1 });
  assert.ok(total < 250, `${total.toFixed(1)} GB on the first day`);
});

// Assumed: 10 Gbit/s for all of them together, figures 30 s late, 150 ms for a revocation, 50 requests an alarm.
// A faster line gets further: what it sends in about 75 seconds comes on top.
test("200 credentials that all start at 799 GB, right after a check, at 10 Gbit/s: the free 1000 GB hold", async () => {
  const SPEED = 10e9 / 8;
  const w = new World();
  w.other = 799 * GB;
  for (let i = 0; i < 200; i++) assert.ok(await w.issue(`${i}`));
  await w.wait(MINUTE);
  const begun = w.now;
  // The line stays full until the last credential is gone.
  const sent = (time) => (Math.max(0, time - begun) / SECOND) * SPEED;
  let requests = 0;
  w.during.usage = () => {
    requests = 1;
    w.other = 799 * GB + sent(w.now - 30 * SECOND);
  };
  w.during.revoke = () => {
    if (++requests > 50) throw new Error("too many subrequests");
    w.now += 150 / 6;
  };
  while (w.valid.size) {
    assert.ok(w.now - begun < 5 * MINUTE, `${w.valid.size} left after 5 minutes`);
    await w.wait(SECOND);
  }
  const total = 799 + sent(w.now) / GB;
  assert.ok(total > 860 && total < 920, `${total.toFixed(0)} GB`);
});

test("keys are digests under a secret, and different for each kind", async () => {
  const keys = await keysOf("secret", { token: "ab", room: "ab", networks: networksOf("2001:db8:1:2:3:4:5:6") });
  assert.deepEqual(keys.map((key) => key.slice(0, 2)), ["m:", "r:", "a:", "n:"]);
  assert.equal(new Set(keys.map((key) => key.slice(2))).size, 4);
  const expected = createHmac("sha256", "secret").update("aroha-watch relay a:2001:db8:1:2").digest("hex").slice(0, 32);
  assert.equal(keys[2], `a:${expected}`);
  assert.notEqual((await keysOf("other", { token: "ab", room: "ab", networks: [] }))[0], keys[0]);
});

test("addresses", () => {
  for (const [address, expected] of [
    ["192.0.2.7", ["a:192.0.2.7"]], ["::ffff:192.0.2.7", ["a:192.0.2.7"]], ["::FFFF:192.0.2.7", ["a:192.0.2.7"]],
    ["2001:db8::1", ["a:2001:db8:0:0", "n:2001:db8:0"]], ["2001:0DB8:0000:0000:ffff::", ["a:2001:db8:0:0", "n:2001:db8:0"]],
    ["2001:db8:1:2:3:4:5:6", ["a:2001:db8:1:2", "n:2001:db8:1"]], ["fe80::1%en0", ["a:fe80:0:0:0", "n:fe80:0:0"]],
    ["::1", ["a:0:0:0:0", "n:0:0:0"]], ["::", ["a:0:0:0:0", "n:0:0:0"]],
    ["", null], ["unknown", null], ["1.2.3", null], ["1.2.3.256", null], ["1:2:3", null], ["1::2::3", null], ["1:2:3:4:5:6:7:8:9", null],
    ["1:2:3:4:5:6:7::8", null], ["2001:db8::12345", null], ["2001:db8::g", null], ["192.0.2.7:80", null], ["::ffff:0:0:1.2.3.4", null],
  ]) assert.deepEqual(networksOf(address), expected, address);
});

test("relay addresses", () => {
  for (const good of ["turn:turn.cloudflare.com:3478?transport=udp", "turns:a.example:443?transport=tcp", "turn:[2001:db8::1]:3478", "turn:a.example"]) {
    assert.ok(isTurn(good), good);
  }
  for (const bad of ["stun:a.example", "https://a.example", "turn:a.example?x=1", "turn: a", "turn:a/b", "", null, 5]) assert.ok(!isTurn(bad), `${bad}`);
});

// Cloudflare's API, through a fetch that the tests answer.

const ENV = { TURN_KEY_ID: "key", TURN_KEY_API_TOKEN: "k1secret", ACCOUNT_ID: "0123456789abcdef".repeat(2), ANALYTICS_TOKEN: "analytics" };
const answered = (status, body) => new Response(status === 204 ? null : typeof body === "string" ? body : JSON.stringify(body), { status });
const usage = (month, day = [], users = []) => ({
  data: { viewer: { accounts: [{ month, day, users }] } }, errors: null,
});
const bytes = (egressBytes, username) => ({ sum: { egressBytes }, ...(username && { dimensions: { username } }) });
const ICE = { iceServers: [
  { urls: ["stun:stun.cloudflare.com:3478"] },
  { urls: ["turn:turn.cloudflare.com:3478?transport=udp", "turns:turn.cloudflare.com:443?transport=tcp"], username: "u.1/x", credential: "c" },
] };

test("not set up in full means not set up", () => {
  assert.ok(cloudflare(ENV));
  for (const name of Object.keys(ENV)) {
    assert.equal(cloudflare({ ...ENV, [name]: undefined }), null, name);
    assert.equal(cloudflare({ ...ENV, [name]: "" }), null, name);
  }
  assert.equal(cloudflare({ ...ENV, ACCOUNT_ID: '"}) { x }' }), null);
});

test("the limit can be lowered, not raised beyond 900", () => {
  for (const [text, limit] of [[undefined, 800], ["", 800], ["500", 500], ["0", 0], ["900", 900], ["5000", 900], ["-1", 0], ["lots", 0], ["Infinity", 900]]) {
    assert.equal(cloudflare({ ...ENV, RELAY_LIMIT_GB: text }).limit, limit, `${text}`);
  }
});

test("what is sent to Cloudflare, and where the secrets go", async () => {
  const sent = [];
  const api = cloudflare(ENV, async (url, options) => {
    sent.push([url, options]);
    return url.endsWith("graphql") ? answered(200, usage([])) : url.endsWith("revoke") ? answered(204) : answered(201, ICE);
  });
  assert.deepEqual(await api.mint(1000), { urls: ICE.iceServers[1].urls, username: "u.1/x", credential: "c" });
  assert.equal(await api.revoke("u.1/x", 1000), true);
  assert.deepEqual(await api.usage(Date.UTC(2026, 11, 24, 1), 1000), { total: 0, day: 0, users: new Map() });
  const base = "https://rtc.live.cloudflare.com/v1/turn/keys/key/credentials";
  assert.deepEqual(sent.map(([url]) => url),
    [`${base}/generate-ice-servers`, `${base}/u.1%2Fx/revoke`, "https://api.cloudflare.com/client/v4/graphql"]);
  assert.deepEqual(sent.map(([, { headers }]) => headers.Authorization), ["Bearer k1secret", "Bearer k1secret", "Bearer analytics"]);
  assert.deepEqual(sent.map(([, { redirect }]) => redirect), ["manual", "manual", "manual"], "a redirect must not carry a secret away");
  assert.equal(sent[0][1].body, '{"ttl":1800}');
  const { query } = JSON.parse(sent[2][1].body);
  const until = 'datetime_leq: "2026-12-24T01:00:00Z"';
  assert.ok(query.includes(`month: callsTurnUsageAdaptiveGroups(limit: 1, filter: { datetime_geq: "2026-11-24T00:00:00Z", ${until} })`));
  assert.ok(query.includes(`day: callsTurnUsageAdaptiveGroups(limit: 1, filter: { datetime_geq: "2026-12-24T00:00:00Z", ${until} })`));
  assert.ok(query.includes(`users: callsTurnUsageAdaptiveGroups(limit: 10000, filter: { datetime_geq: "2026-12-23T00:00:00Z", ${until} }, orderBy`));
  assert.equal(query.split("{").length, query.split("}").length);
  // Cloudflare answers what it was asked before with the figures of then.
  await api.usage(Date.UTC(2026, 11, 24, 1, 0, 1), 1000);
  const later = JSON.parse(sent[3][1].body).query;
  for (const name of ["month", "day", "users"]) {
    const part = (text) => text.match(new RegExp(`${name}: \\w+\\([^)]*\\)`))[0];
    assert.notEqual(part(later), part(query), name);
  }
});

test("usage: nothing yet is zero, anything odd is unknown", async () => {
  const ask = (response) => {
    const w = new World();
    const api = cloudflare(ENV, async () => {
      if (response instanceof Error) throw response;
      return response;
    });
    Object.assign(w.host, { usage: api.usage });
    return w.issue();
  };
  assert.ok(await ask(answered(200, usage([]))), "an account without any traffic");
  assert.ok(await ask(answered(200, usage([bytes(799e9)], [bytes(1)], [bytes(1, "x")]))));
  for (const [name, response] of Object.entries({
    "at the limit": answered(200, usage([bytes(800e9)])),
    "the names add up to more": answered(200, usage([bytes(1)], [], [bytes(500e9, "x"), bytes(300e9, "y")])),
    "HTTP 500": answered(500, "secret trouble"),
    "HTTP 403": answered(403, usage([])),
    "HTTP 204": answered(204),
    "a redirect": answered(302, ""),
    "network error": new TypeError("fetch failed"),
    "timeout": new DOMException("late", "TimeoutError"),
    "not JSON": answered(200, "<html>"),
    "GraphQL errors": answered(200, { data: null, errors: [{ message: "no" }] }),
    "errors beside data": answered(200, { ...usage([]), errors: [{ message: "partly" }] }),
    "no accounts: the token may not see it": answered(200, { data: { viewer: { accounts: [] } }, errors: null }),
    "null": answered(200, null),
    "no data": answered(200, {}),
    "a part missing": answered(200, { data: { viewer: { accounts: [{ month: [], day: [] }] } } }),
    "two months": answered(200, usage([bytes(1), bytes(2)])),
    "bytes as text": answered(200, usage([bytes("5")])),
    "bytes missing": answered(200, usage([{ sum: {} }])),
    "negative": answered(200, usage([bytes(-1)])),
    "null group": answered(200, usage([null])),
    "users without a name": answered(200, usage([], [], [bytes(1)])),
  })) assert.equal(await ask(response), null, name);
});

test("a credential that is not complete is none", async () => {
  const [, server] = ICE.iceServers;
  for (const [name, response] of Object.entries({
    "HTTP 200": answered(200, ICE), "HTTP 401": answered(401, ICE), "not JSON": answered(201, "?"), "empty": answered(201, {}),
    "no TURN server": answered(201, { iceServers: [ICE.iceServers[0]] }), "no password": answered(201, { iceServers: [{ ...server, credential: undefined }] }),
    "only STUN addresses": answered(201, { iceServers: [{ ...server, urls: ["stun:x"] }] }),
    "a name without end": answered(201, { iceServers: [{ ...server, username: "x".repeat(513) }] }),
  })) {
    const w = new World();
    w.host.mint = cloudflare(ENV, async () => response).mint;
    assert.equal(await w.issue(), null, name);
    assert.equal(w.saved.credentials.length, 0, name);
  }
});

test("only 204 is a revocation", async () => {
  for (const [status, done] of [[204, true], [200, false], [404, false], [500, false]]) {
    assert.equal(await cloudflare(ENV, async () => answered(status, "")).revoke("u", 1000), done, `${status}`);
  }
});

test("a hanging Cloudflare is given up", async () => {
  const api = cloudflare(ENV, (url, { signal }) => new Promise((_, reject) => signal.addEventListener("abort", () => reject(signal.reason))));
  // Such a signal alone does not keep Node running.
  const alive = setInterval(() => {}, 10);
  await assert.rejects(api.usage(T0, 30), { name: "TimeoutError" });
  clearInterval(alive);
});

test("a refused answer is let go, or it would keep the object awake", async () => {
  let cancelled = false;
  const body = new ReadableStream({ cancel: () => void (cancelled = true) });
  assert.equal(await cloudflare(ENV, async () => new Response(body, { status: 500 })).usage(T0, 1000), null);
  assert.ok(cancelled);
});

test("the usage is read per name", () => {
  const { total, day, users } = readUsage(usage([bytes(10)], [bytes(4)], [bytes(3, "a"), bytes(1, "b"), bytes(2, "a")]));
  assert.deepEqual([total, day, [...users]], [10, 4, [["a", 5], ["b", 1]]]);
  assert.equal(readUsage({ data: { viewer: { accounts: [] } } }), null);
});
