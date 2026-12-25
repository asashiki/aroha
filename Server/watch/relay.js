// Who gets a credential for the voice relay, and when to stop. Relayed traffic costs somebody money and the relay is
// open to everyone who has read this, so whatever is unclear is refused. No clock, no timers, no platform calls:
// worker.js runs one desk for all rooms, serve.js one in memory. Nothing here may log.

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;
const GB = 1e9;

export const RELAY = {
  life: 30 * MINUTE, // of a credential, and so of the damage if the desk itself cannot run
  live: 200, // credentials at a time
  // Credentials an hour, by the first letter of a key: member, room, address (IPv6: /64), IPv6 /48.
  // Four people in one flat who renew before the end need 12; the rest is for reconnecting and for neighbours.
  hourly: { m: 6, r: 24, a: 24, n: 48 },
  // Bytes in 24 hours. An hour of voice among four is about 70 MB for each.
  daily: { a: 3 * GB, n: 12 * GB },
  heavy: GB, // more than this on one credential is not voice
  blocked: DAY,
  limit: 800, // GB in 31 days; the first 1000 are free
  most: 900,
  days: 20, // a day may use this part of the limit; then nobody new gets in, and at twice as much all are out
  fresh: 2 * MINUTE, // how old the usage may be when a credential is issued
  blind: 5 * MINUTE, // without knowing the usage, everything is revoked
  check: MINUTE,
  settle: 2 * MINUTE, // traffic may still show up so long after a credential has ended
  retry: 10_000, // after the usage could not be read
  patience: 3_500, // the room stops waiting soon after
  // Cloudflare lets six requests wait for an answer at a time, and on the free plan an alarm make 50.
  parallel: 6,
  batch: 45, // revocations by one alarm; the next one comes `soon`
  soon: 1000,
};

/**
 * The host gives `now()`, `save(state)`, `alarm(at)`, `clear()` and `mint(ms)`, and where usage is counted `limit` (GB),
 * `usage(now, ms)` and `revoke(username, ms)`. Any of them may fail, storage too; from the last three, whatever is not a
 * result counts as a failure. The state is all that a desk needs to go on in a new instance.
 */
export class Desk {
  #host;
  #state;
  #minting = []; // keys of credentials being made
  #asking = null;
  #failed = -Infinity;

  constructor(host, state) {
    this.#host = host;
    this.#state = state ?? fresh();
  }

  /** `{ urls, username, credential, expires }` or null. `keys` come from `keysOf`. */
  async issue(keys) {
    const begun = this.#host.now();
    if (this.#isFull(keys, begun) || this.#isBlocked(keys, begun)) return null;
    this.#minting.push(keys); // others who ask meanwhile have to see it
    try {
      if (!(await this.#knowsUsage(begun))) return null;
      const now = this.#host.now();
      const left = begun + RELAY.patience - now;
      if (this.#isOver() || this.#isBlocked(keys, now) || left < 1000) return null;

      const minted = await attempt(() => this.#host.mint(left));
      if (!minted) return null;
      // Remembered before it is given away: what is not on the list cannot be revoked.
      const { urls, username, credential } = minted;
      const entry = { username, keys, end: now + RELAY.life, bytes: 0, revoke: false, tries: 0 };
      this.#state.credentials.push(entry);
      for (const key of keys) (this.#state.issued[key] ??= []).push(now);
      const after = this.#host.now();
      // A lot can have happened while it was made. And only what is stored and will be looked at may be given away.
      if (this.#isOver() || this.#isBlocked(keys, after) || after - begun > RELAY.patience
        || !(await this.#wake(after + RELAY.check)) || !this.#save()) entry.revoke = true;
      if (!entry.revoke) return { urls, username, credential, expires: entry.end };
      await this.#wake(after);
      this.#save();
      return null;
    } finally {
      this.#minting.splice(this.#minting.indexOf(keys), 1);
    }
  }

  /**
   * The alarm: every minute while credentials are out, then once more to forget the last counts. It revokes before it
   * stores anything, because storage may be what fails. Throws when it cannot arrange the next look.
   */
  async tick() {
    this.#state.due = null;
    let soon = false;
    if (this.#host.usage && this.#state.credentials.length) {
      await this.#measure();
      const { figure } = this.#state;
      const blind = !figure || this.#host.now() - figure.at >= RELAY.blind;
      if (blind || !this.#host.limit) this.#markAll(); // a limit of 0 is the owner's emergency switch
      soon = await this.#revoke();
    }
    if (await this.#plan(soon)) return;
    // Nobody will look again, so nothing may go on.
    this.#markAll();
    await this.#revoke();
    this.#save();
    throw new Error("no alarm");
  }

  #markAll() {
    for (const entry of this.#live(this.#host.now())) entry.revoke = true;
  }

  /** Ends what is marked: what failed before comes last, otherwise the heaviest first. True when it works and more is left. */
  async #revoke() {
    const marked = () => this.#live(this.#host.now()).filter(({ revoke }) => revoke);
    const queue = marked().sort((a, b) => a.tries - b.tries || b.bytes - a.bytes).slice(0, RELAY.batch);
    let done = 0;
    await Promise.all(Array.from({ length: RELAY.parallel }, async () => {
      for (let entry; (entry = queue.shift());) {
        entry.tries++;
        if (!(await attempt(() => this.#host.revoke(entry.username, RELAY.patience)))) continue;
        entry.end = this.#host.now();
        done++;
      }
    }));
    return done > 0 && marked().length > 0;
  }

  #live(now) {
    return this.#state.credentials.filter(({ end }) => now < end);
  }

  #isFull(keys, now) {
    const waiting = this.#minting;
    return this.#live(now).length + waiting.length >= RELAY.live || keys.some((key) => {
      const issued = (this.#state.issued[key] ?? []).filter((time) => now - time < HOUR);
      return issued.length + waiting.filter((other) => other.includes(key)).length >= RELAY.hourly[key[0]];
    });
  }

  #isBlocked(keys, now) {
    return keys.some((key) => this.#state.blocked[key] > now);
  }

  #isOver() {
    if (!this.#host.usage) return false;
    const { figure } = this.#state;
    const limit = this.#host.limit * GB;
    return !figure || figure.total >= limit || figure.day >= limit / RELAY.days;
  }

  /** Bytes of the last 24 hours. */
  #used(key) {
    const past = Object.values(this.#state.used[key] ?? {}).reduce((sum, bytes) => sum + bytes, 0);
    return this.#state.credentials.reduce((sum, { keys, bytes }) => sum + (keys.includes(key) ? bytes : 0), past);
  }

  async #knowsUsage(now) {
    if (!this.#host.usage) return true;
    const { figure } = this.#state;
    if (figure && now - figure.at <= RELAY.fresh) return true;
    if (now - this.#failed < RELAY.retry || !(await this.#measure())) return false;
    const known = this.#host.now();
    if (this.#live(known).some(({ revoke }) => revoke)) await this.#wake(known);
    this.#save();
    return true;
  }

  /** Reads the usage and draws the consequences. Whoever asks while a question is out gets the same answer. */
  #measure() {
    this.#asking ??= this.#ask().finally(() => (this.#asking = null));
    return this.#asking;
  }

  async #ask() {
    const at = this.#host.now();
    const found = await attempt(() => this.#host.usage(at, RELAY.patience - 1000));
    const now = this.#host.now();
    if (!found) {
      this.#failed = now;
      return false;
    }
    // Within a date neither can fall: an answer that says so is wrong.
    const { figure } = this.#state;
    const old = figure && Math.floor(figure.at / DAY) === Math.floor(at / DAY) ? figure : { total: 0, day: 0 };
    this.#state.figure = { at, total: Math.max(found.total, old.total), day: Math.max(found.day, old.day) };
    this.#judge(found.users, now);
    return true;
  }

  #judge(users, now) {
    const { figure, credentials, blocked } = this.#state;
    const block = (key) => {
      if (!(blocked[key] > now)) blocked[key] = now + RELAY.blocked;
    };
    for (const entry of credentials) {
      entry.bytes = Math.max(entry.bytes, users.get(entry.username) ?? 0);
      // Not the whole /48: other people live there.
      if (entry.bytes > RELAY.heavy) entry.keys.filter((key) => key[0] !== "n").forEach(block);
    }
    for (const key of new Set(credentials.flatMap(({ keys }) => keys))) {
      if (this.#used(key) >= (RELAY.daily[key[0]] ?? Infinity)) block(key);
    }
    for (const entry of this.#live(now)) {
      // The others in the room may be honest; what comes from the same address is the same person's.
      const limit = this.#host.limit * GB;
      entry.revoke ||= figure.total >= limit || figure.day >= (2 * limit) / RELAY.days
        || this.#isBlocked(entry.keys.filter((key) => key[0] !== "r"), now);
    }
  }

  /** Forgets whatever no longer counts. */
  #tidy(now) {
    const { issued, used, blocked } = this.#state;
    this.#state.credentials = this.#state.credentials.filter(({ keys, end, bytes }) => {
      if (now < end + RELAY.settle) return true;
      if (bytes) {
        const hour = Math.floor(now / HOUR) * HOUR;
        for (const key of keys.filter((key) => key[0] in RELAY.daily)) {
          used[key] ??= {};
          used[key][hour] = (used[key][hour] ?? 0) + bytes;
        }
      }
      return false;
    });
    for (const key in issued) if (!(issued[key] = issued[key].filter((time) => now - time < HOUR)).length) delete issued[key];
    for (const key in used) {
      for (const hour in used[key]) if (now - hour >= DAY) delete used[key][hour];
      if (!Object.keys(used[key]).length) delete used[key];
    }
    for (const key in blocked) if (blocked[key] <= now) delete blocked[key];
  }

  /** Forgets, arranges the next look and stores the result. False when there will be no look. */
  async #plan(soon) {
    const now = this.#host.now();
    this.#tidy(now);
    const { figure, credentials, issued, used, blocked } = this.#state;
    const midnight = figure ? (Math.floor(figure.at / DAY) + 1) * DAY : 0;
    const ends = [
      ...Object.values(issued).flat().map((time) => time + HOUR),
      ...Object.values(used).flatMap(Object.keys).map((hour) => Number(hour) + DAY),
      ...Object.values(blocked),
      // A stop is remembered for its date, in case a later answer knows nothing of it.
      ...(midnight > now && this.#isOver() ? [midnight] : []),
    ];
    const busy = credentials.length > 0 || this.#minting.length > 0;
    if (!busy && !ends.length) {
      this.#state = fresh();
      await this.#host.clear();
      return true;
    }
    const watched = await this.#wake(busy ? now + (soon ? RELAY.soon : RELAY.check) : Math.min(...ends));
    this.#save();
    return watched;
  }

  /** Sooner if need be, never later: otherwise a stream of requests could put the check off for ever. False if it failed. */
  async #wake(at) {
    const { due } = this.#state;
    const lost = due !== null && this.#host.now() - due > RELAY.check;
    if (due !== null && due <= at && !lost) return true;
    this.#state.due = at;
    if ((await attempt(() => this.#host.alarm(at))) !== null) return true;
    this.#state.due = null;
    return false;
  }

  /** False if it failed. The desk goes on with what it has in memory. */
  #save() {
    try {
      this.#host.save(this.#state);
      return true;
    } catch {
      return false;
    }
  }
}

function fresh() {
  return { figure: null, credentials: [], issued: {}, used: {}, blocked: {}, due: null };
}

async function attempt(work) {
  try {
    return await work();
  } catch {
    return null;
  }
}

/** The keys under which somebody is counted: digests, so that neither storage nor a tag holds an address or a token. */
export async function keysOf(secret, { token, room, networks }) {
  const text = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", text.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return Promise.all([`m:${token}`, `r:${room}`, ...networks].map(async (value) => {
    const digest = new Uint8Array(await crypto.subtle.sign("HMAC", key, text.encode(`aroha-watch relay ${value}`)));
    return value.slice(0, 2) + Array.from(digest.subarray(0, 16), (byte) => byte.toString(16).padStart(2, "0")).join("");
  }));
}

/** What an address is counted as: itself, or for IPv6 its /64, which one customer has at least, and its /48. */
export function networksOf(address) {
  const four = /^(?:::ffff:)?(\d{1,3}(?:\.\d{1,3}){3})$/i.exec(address)?.[1];
  if (four) return four.split(".").every((part) => part <= 255) ? [`a:${four}`] : null;
  const halves = address.toLowerCase().split("%")[0].split("::");
  const [head, tail] = halves.map((half) => (half ? half.split(":") : []));
  const missing = 8 - head.length - (tail?.length ?? 0);
  if (halves.length > 2 || (tail ? missing < 1 : missing !== 0)) return null;
  const groups = [...head, ...Array(missing).fill("0"), ...(tail ?? [])];
  if (!groups.every((group) => /^[0-9a-f]{1,4}$/.test(group))) return null;
  const plain = groups.map((group) => parseInt(group, 16).toString(16));
  return [`a:${plain.slice(0, 4).join(":")}`, `n:${plain.slice(0, 3).join(":")}`];
}

export function isTurn(url) {
  return typeof url === "string" && /^turns?:[\w.:[\]-]+(\?transport=(udp|tcp))?$/.test(url);
}

/** Cloudflare's side of a desk's host, or null when it is not set up. */
export function cloudflare(env, fetch) {
  const { TURN_KEY_ID: id, TURN_KEY_API_TOKEN: secret, ACCOUNT_ID: account, ANALYTICS_TOKEN: analytics } = env;
  if (!id || !secret || !analytics || !/^[0-9a-f]{32}$/.test(account)) return null;
  // For tests against a stand-in; nothing else sets them.
  const turn = `${env.TURN_API ?? "https://rtc.live.cloudflare.com"}/v1/turn/keys/${encodeURIComponent(id)}/credentials`;
  const graphql = env.GRAPHQL_API ?? "https://api.cloudflare.com/client/v4/graphql";

  async function post(url, token, body, status, ms) {
    const response = await fetch(url, {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
      body: body && JSON.stringify(body),
      redirect: "manual",
      signal: AbortSignal.timeout(ms),
    });
    if (response.status === status) return response;
    await response.body?.cancel(); // an open answer would keep the object awake
    return null;
  }

  return {
    limit: limitOf(env.RELAY_LIMIT_GB),

    async mint(ms) {
      const response = await post(`${turn}/generate-ice-servers`, secret, { ttl: RELAY.life / 1000 }, 201, ms);
      const server = (await response?.json())?.iceServers.find(({ username }) => username);
      const { username, credential } = server ?? {};
      const urls = server?.urls.filter(isTurn).slice(0, 10);
      const sane = (text) => typeof text === "string" && text.length > 0 && text.length <= 512;
      return sane(username) && sane(credential) && urls.length ? { urls, username, credential } : null;
    },

    async revoke(username, ms) {
      return (await post(`${turn}/${encodeURIComponent(username)}/revoke`, secret, undefined, 204, ms)) !== null;
    },

    async usage(now, ms) {
      const day = (time) => new Date(time).toISOString().slice(0, 10);
      // To the second, so that it never asks the same twice: a range that Cloudflare knows already keeps its old figures,
      // for minutes at least, and the limits would go by those.
      const until = `${new Date(now).toISOString().slice(0, 19)}Z`;
      const groups = (name, from, limit, more = "") =>
        `${name}: callsTurnUsageAdaptiveGroups(limit: ${limit}, filter: { datetime_geq: "${day(from)}T00:00:00Z", datetime_leq: "${until}" }`
        + `${more && ", orderBy: [sum_egressBytes_DESC]"}) { ${more} sum { egressBytes } }`;
      // 31 dates with today, as long as any month: the day on which the free month starts is not documented.
      const query = `{ viewer { accounts(filter: { accountTag: "${account}" }) { ${groups("month", now - 30 * DAY, 1)} `
        + `${groups("day", now, 1)} ${groups("users", now - 2 * HOUR, 10_000, "dimensions { username }")} } } }`;
      const response = await post(graphql, analytics, { query }, 200, ms);
      return response && readUsage(await response.json());
    },
  };
}

/** GB, or 0 for a value that makes no sense. */
function limitOf(text) {
  if (text === undefined || text === "") return RELAY.limit;
  const limit = Number(text);
  return limit >= 0 ? Math.min(limit, RELAY.most) : 0;
}

/** `{ total, day, users }` in bytes, or null. No groups at all means no traffic yet; no account means no access. */
export function readUsage({ data, errors }) {
  const accounts = data?.viewer?.accounts;
  if (errors?.length || !Array.isArray(accounts) || accounts.length !== 1) return null;
  const { month, day, users } = accounts[0];
  const all = [month, day, users];
  if (!all.every(Array.isArray) || month.length > 1 || day.length > 1) return null;
  if (!all.flat().every((group) => Number.isFinite(group?.sum?.egressBytes) && group.sum.egressBytes >= 0)) return null;
  if (!users.every(({ dimensions }) => typeof dimensions?.username === "string")) return null;
  const sum = (groups) => groups.reduce((bytes, group) => bytes + group.sum.egressBytes, 0);
  const byName = new Map();
  for (const { dimensions, sum: { egressBytes } } of users) byName.set(dimensions.username, (byName.get(dimensions.username) ?? 0) + egressBytes);
  // The figures are estimates from samples: the largest one counts.
  return { total: Math.max(sum(month), sum(day), sum(users)), day: sum(day), users: byName };
}
