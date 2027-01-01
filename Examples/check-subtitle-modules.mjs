// The two subtitle modules against a pretend player and AI service. Offline: runs the exact scripts offered in Discover.
//
//   node Examples/check-subtitle-modules.mjs
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { runInNewContext } from "node:vm";

const load = (name) => readFile(new URL(`../modules/${name}.arohaplugin/main.js`, import.meta.url), "utf8");
const translate = await load("subtitle-translate"), speech = await load("speech-subtitles");
const plain = (value) => value === undefined ? undefined : JSON.parse(JSON.stringify(value));

/** One launch of the app. `kept` is what survives a relaunch: settings and cache. */
class Player {
  constructor(script, kept = { settings: {}, cache: new Map() }) {
    Object.assign(this, { kept, film: "s/1", position: 0, duration: 1000, tracks: [], comments: [], replaced: null, added: [], chats: [], heard: [] });
    this.status = { chat: true, transcribe: true };
    this.playback = []; this.changed = []; this.commentsChanged = []; this.waiting = new Set(); this.reads = 0;
    this.answer = (lines) => ({ lines: Object.fromEntries(Object.entries(lines).map(([n, text]) => [n, "译" + text])) });
    this.hear = () => ({ segments: [] });
    const player = this;
    const running = (work) => new Promise((ok, no) => {
      const cancel = () => { player.waiting.delete(cancel); no(new Error("已取消")); };
      player.waiting.add(cancel);
      setImmediate(async () => {
        try { const value = await work(); if (player.waiting.delete(cancel)) ok(plain(value)); } catch (error) { if (player.waiting.delete(cancel)) no(error); }
      });
    });
    const aroha = {
      settings: { get: (key) => kept.settings[key], set: (key, value) => { kept.settings[key] = value; } },
      log: (text) => { throw new Error("logged: " + text); },
      onPlayback: (f) => player.playback.push(f),
      player: { get film() { return player.film; }, get position() { return player.position; }, get duration() { return player.duration; }, title: "Film" },
      ai: {
        status: () => player.status,
        chat: ({ messages, json }) => running(async () => {
          // OpenAI refuses to answer in JSON when nothing in the messages says so.
          assert(json && messages.some(({ content }) => /json/i.test(content)));
          const asked = JSON.parse(messages[1].content);
          player.chats.push(asked);
          const reply = await player.answer(asked.lines, asked, messages[0].content);
          return { text: typeof reply === "string" ? reply : JSON.stringify(reply), finish: "stop" };
        }),
        translate: (asked) => running(async () => {
          player.systemAsked = [...player.systemAsked ?? [], plain(asked)];
          return { texts: asked.texts.map((text) => "系" + text), from: player.spoken ?? "ja" };
        }),
        transcribe: (asked) => running(async () => {
          player.heard.push(plain(asked));
          const to = Math.min(asked.from + asked.length, player.duration);
          return { from: asked.from, to, done: to >= player.duration, silent: false, track: "日语", ...await player.hear(asked, to) };
        }),
        cancel: () => { for (const cancel of [...player.waiting]) cancel(); },
      },
      subtitles: {
        panel: (_, open) => { player.open = open; },
        list: () => plain(player.tracks),
        read: async (id) => { player.reads += 1; await player.reading; return { cues: plain(player.tracks.find((t) => t.id === id).cues) }; },
        add: (track) => {
          player.added.push(plain(track));
          const known = player.tracks.find((t) => t.own === track.id);
          if (known) Object.assign(known, { title: track.title, cues: plain(track.cues) });
          else player.tracks.push({ id: 100 + player.tracks.length, text: true, own: track.id, title: track.title, cues: plain(track.cues) });
          if (track.select === "primary") player.tracks.forEach((t) => { t.selected = t.own === track.id; });
        },
        onChange: (f) => player.changed.push(f),
      },
      danmaku: { texts: () => plain(player.comments), replace: (map) => { player.replaced = plain(map); }, onChange: (f) => player.commentsChanged.push(f) },
      cache: {
        get: async (key) => kept.cache.has(key) ? JSON.parse(kept.cache.get(key)) : undefined,
        set: async (key, value) => { assert(key.length <= 200); kept.cache.set(key, JSON.stringify(value)); },
        remove: async (key) => { kept.cache.delete(key); },
      },
    };
    runInNewContext(script, { aroha, setTimeout: (f) => setImmediate(f), clearTimeout: clearImmediate });
    this.open({ isOpen: true, show: (view) => { this.view = view; }, redraw: () => { this.view(); } });
  }

  subtitle(cues, more) { this.tracks.push({ id: this.tracks.length + 1, title: "原文", text: true, own: null, selected: this.tracks.length === 0, cues, ...more }); }
  parts() {
    const all = [], walk = (part) => [part].flat(Infinity).filter(Boolean).forEach((p) => { all.push(p); walk(p.children); });
    walk(this.view());
    return all;
  }
  words() { return this.parts().flatMap((p) => [p.text, p.title]).filter(Boolean).join("|"); }
  part(title) { return this.parts().find((p) => p.title === title) ?? assert.fail(`no ${title} in ${this.words()}`); }
  tap(title) { const part = this.part(title); assert(!part.disabled, title); part.onTap(); }
  async event(type) { for (const f of this.playback) f({ type }); await settle(); }
  get running() { return this.parts().some((p) => p.title === "取消"); }
  async finish() { await until(() => !this.running); await settle(); }
  get last() { return this.added.at(-1); }
}

async function until(done) {
  for (let i = 0; i < 20000; i++) { if (done()) return; await new Promise(setImmediate); }
  assert.fail("never happened: " + done);
}
const settle = async () => { for (let i = 0; i < 20; i++) await new Promise(setImmediate); };
const WORDS = ["red", "house", "river", "night", "again", "maybe", "never", "doctor", "window", "train"];
const cues = (n, from = 0) => Array.from({ length: n }, (_, i) => ({ start: from + i * 4, end: from + i * 4 + 3, text: `${WORDS[i % 10]} ${WORDS[(i * 7 + 3) % 10]} ${i}` }));

const checks = {
  async "every line keeps its time and place"() {
    const p = new Player(translate), source = cues(95);
    p.subtitle(source);
    p.tap("翻译");
    await p.finish();
    assert.deepEqual(p.last.cues, source.map((cue) => ({ ...cue, text: "译" + cue.text })));
    assert.equal(p.last.language, "zh-Hans");
    assert.equal(p.added.filter((track) => track.select).length, 1, "selected once, later the choice is the viewer's");
    p.part("重新翻译");
  },

  async "starts where the viewer is"() {
    const p = new Player(translate);
    p.subtitle(cues(200));
    p.position = 400;
    p.tap("翻译");
    await until(() => p.added.length > 0);
    assert.equal(Object.keys(p.chats[0].lines)[0], "101");
    assert.equal(p.chats[0].before.length, 6);
    assert.equal(p.added[0].cues.length, 200, "lines that are still to come show the original");
    await p.finish();
    assert(p.last.cues.every((cue) => cue.text.startsWith("译")));
  },

  async "missing, merged, empty and untranslated lines are asked again"() {
    const p = new Player(translate), source = cues(60);
    source[44].text = "This whole sentence comes back as it was";
    p.subtitle(source);
    const seen = new Set();
    p.answer = (lines) => {
      const out = {}, once = (n) => lines[n] && !seen.has(n) && seen.add(n), numbers = Object.keys(lines);
      for (const n of numbers) out[n] = "译" + lines[n];
      if (once("5")) { out["4"] += out["5"]; delete out["5"]; }
      if (once("20")) out["20"] = "  ";
      if (once("30")) out["30"] = out["29"] ?? "";
      if (once("45")) out["45"] = lines["45"];
      if (once("50")) out["999"] = "多出来的一行";
      return { lines: out };
    };
    p.tap("翻译");
    await p.finish();
    assert.deepEqual(p.last.cues.map((cue) => cue.text), source.map((cue) => "译" + cue.text));
    assert.equal(p.last.cues.length, 60);
  },

  async "a line that never works keeps the original, the others are fine"() {
    const p = new Player(translate), source = cues(40);
    p.subtitle(source);
    p.answer = (lines) => {
      if (lines["12"]) { if (Object.keys(lines).length === 1) throw new Error("AI 服务没有接受这段内容（400）"); return "sorry"; }
      return { lines: Object.fromEntries(Object.entries(lines).map(([n, text]) => [n, "译" + text])) };
    };
    p.tap("翻译");
    await p.finish();
    assert.deepEqual(p.last.cues.flatMap((cue, i) => cue.text.startsWith("译") ? [] : [i]), [11]);
    assert.match(p.words(), /1 句未译/);
  },

  async "a model that can't do it is given up soon"() {
    const p = new Player(translate);
    p.subtitle(cues(400));
    p.answer = () => "I'm sorry, I can't.";
    p.tap("翻译");
    await p.finish();
    assert(p.chats.length <= 9, `${p.chats.length} requests`);
    assert.match(p.words(), /换一个对话模型/);
    assert.equal(p.added.length, 0);
  },

  async "an error keeps what is done and goes on from there"() {
    const p = new Player(translate);
    p.subtitle(cues(200));
    let left = 3;
    const good = p.answer;
    p.answer = (lines) => { if (left-- <= 0) throw new Error("AI 服务的余额不足"); return good(lines); };
    p.tap("翻译");
    await p.finish();
    assert.match(p.words(), /余额不足/);
    const done = p.last.cues.filter((cue) => cue.text.startsWith("译")).length;
    assert(done >= 40, String(done));
    p.answer = good;
    p.chats = [];
    p.tap("继续翻译");
    await p.finish();
    assert.equal(p.chats.flatMap((chat) => Object.keys(chat.lines)).length, 200 - done);
    assert(p.last.cues.every((cue) => cue.text.startsWith("译")));
  },

  async "cancel stops the requests at once"() {
    const p = new Player(translate);
    p.subtitle(cues(300));
    p.tap("翻译");
    await until(() => p.added.length > 0);
    p.tap("取消");
    await p.finish();
    const asked = p.chats.length;
    await settle();
    assert.equal(p.chats.length, asked);
    assert.doesNotMatch(p.words(), /已取消/);
    p.part("继续翻译");
  },

  async "after a relaunch the result is there without a question"() {
    const p = new Player(translate);
    p.subtitle(cues(30));
    p.tap("翻译");
    await p.finish();
    p.part("双语").onChange(true);
    assert.equal(p.last.cues[3].note, p.tracks[0].cues[3].text);

    const next = new Player(translate, p.kept);
    next.subtitle(cues(30));
    await next.event("started");
    assert.equal(next.chats.length + next.reads, 0);
    assert.equal(next.last.cues[3].text, p.last.cues[3].text);
    assert.equal(next.last.select, "primary");

    const other = new Player(translate, p.kept);
    other.film = "s/2";
    other.subtitle(cues(30));
    await other.event("started");
    assert.equal(other.added.length, 0);
  },

  async "a finished track comes back the way the viewer left it"() {
    for (const [script, button, again] of [[translate, "翻译", "重新翻译"], [speech, "识别", "重新识别"]]) {
      const p = new Player(script), own = () => p.tracks.find((track) => track.own), changed = () => { p.changed.forEach((f) => f()); return settle(); };
      const relaunched = async () => { const next = new Player(script, p.kept); await next.event("started"); assert.equal(next.added.length, 1); return next.added[0].select; };
      p.subtitle(cues(300));
      p.duration = 1200;
      p.hear = ({ from }) => ({ segments: [{ start: from + 1, end: from + 3, text: `line at ${from}`, noSpeech: 0, quiet: false }] });
      p.tap(button);
      await until(() => p.added.length > 0);
      assert(own().selected);
      await p.finish();
      assert.equal(p.added.filter((track) => track.select).length, 1, "growing never moves it");
      await changed();
      assert.equal(await relaunched(), "primary");

      Object.assign(own(), { selected: false, secondary: true });
      await changed();
      assert.equal(await relaunched(), "secondary");
      // Asked for again, it stays where it is.
      p.added = [];
      p.tap(again);
      await until(() => p.added.length > 0);
      await p.finish();
      assert(p.added.every((track) => !track.select));

      Object.assign(own(), { secondary: false });
      await changed();
      assert.equal(await relaunched(), undefined);

      // The film ends: the track is gone, but nobody switched it off.
      own().selected = true;
      await changed();
      own().selected = false;
      p.changed.forEach((f) => f());
      p.tracks = [];
      p.changed.forEach((f) => f());
      await p.event("ended");
      assert.equal(await relaunched(), "primary");
    }
  },

  async "switched off while it grows, it stays off"() {
    for (const [script, button] of [[translate, "翻译"], [speech, "识别"]]) {
      const p = new Player(script);
      p.subtitle(cues(300));
      p.duration = 1200;
      p.hear = ({ from }) => ({ segments: [{ start: from + 1, end: from + 3, text: `line at ${from}`, noSpeech: 0, quiet: false }] });
      p.tap(button);
      await until(() => p.added.length > 0);
      const own = p.tracks.find((track) => track.own);
      own.selected = false;
      p.changed.forEach((f) => f());
      await p.finish();
      assert(!own.selected && p.added.length > 2);
      const next = new Player(script, p.kept);
      await next.event("started");
      assert.equal(next.last.select, undefined);
    }
  },

  async "comments wanted later don't pay for the subtitle again"() {
    const p = new Player(translate);
    p.subtitle(cues(40));
    p.comments = [{ text: "かわいい", count: 2 }, { text: "ここ好き", count: 9 }];
    p.answer = (lines) => ({ lines: Object.fromEntries(Object.entries(lines).map(([n, text]) => [n, `译${text.length}个字`])) });
    p.tap("翻译");
    await p.finish();
    p.part("同时翻译弹幕").onChange(true);
    await settle();
    p.chats = [];
    p.tap("翻译弹幕");
    await p.finish();
    assert.deepEqual(p.chats.map((chat) => Object.values(chat.lines)), [["ここ好き", "かわいい"]]);
    assert.deepEqual(p.replaced, { かわいい: "译4个字", ここ好き: "译4个字" });
    // Now nothing is left, so the button means all of it.
    p.chats = [];
    p.tap("重新翻译");
    await p.finish();
    assert.equal(p.chats.flatMap((chat) => Object.keys(chat.lines)).length, 42);
  },

  async "a subtitle that has grown pays for its new lines only"() {
    const p = new Player(translate);
    p.subtitle(cues(40));
    p.tap("翻译");
    await p.finish();
    p.tracks[0].cues = cues(55);
    p.chats = [];
    p.tap("重新翻译");
    await p.finish();
    assert.equal(p.chats.flatMap((chat) => Object.keys(chat.lines)).length, 15);
    assert.equal(p.last.cues.filter((cue) => cue.text.startsWith("译")).length, 55);
  },

  async "after a cancel the display can still be changed"() {
    const p = new Player(translate);
    p.subtitle(cues(300));
    p.tap("翻译");
    await until(() => p.added.length > 0);
    p.tap("取消");
    await p.finish();
    const asked = p.chats.length;
    p.part("双语").onChange(true);
    assert(p.last.cues.some((cue) => cue.note));
    p.part("双语").onChange(false);
    assert(!p.last.cues.some((cue) => cue.note));
    await settle();
    assert.equal(p.chats.length, asked);
  },

  async "a canceled second translation leaves the first one"() {
    const p = new Player(translate);
    p.subtitle(cues(300));
    p.tap("翻译");
    await p.finish();
    p.tap("重新翻译");
    await until(() => p.running);
    p.tap("取消");
    await p.finish();
    assert(p.last.cues.every((cue) => cue.text.startsWith("译")));
    p.part("重新翻译");
    const next = new Player(translate, p.kept);
    await next.event("started");
    assert(next.last.cues.every((cue) => cue.text.startsWith("译")));
  },

  async "comments come back only in the language that is wanted now"() {
    const p = new Player(translate);
    p.subtitle(cues(5));
    p.comments = [{ text: "ここ好き", count: 9 }];
    p.part("同时翻译弹幕").onChange(true);
    p.answer = (lines) => ({ lines: Object.fromEntries(Object.entries(lines).map(([n, text]) => [n, `译${text.length}个字`])) });
    p.tap("翻译");
    await p.finish();
    p.part("同时翻译弹幕").onChange(false);
    p.part("翻译成").onChange("en");
    p.answer = (lines) => ({ lines: Object.fromEntries(Object.entries(lines).map(([n, text]) => [n, "EN " + text.length])) });
    p.tap("翻译");
    await p.finish();
    // Left off: nothing comes back, in no language.
    const off = new Player(translate, p.kept);
    off.comments = p.comments;
    await off.event("started");
    assert.equal(off.replaced, null);
    p.kept.settings.comments = true;

    const next = new Player(translate, p.kept);
    next.comments = p.comments;
    await next.event("started");
    assert.equal(next.last.language, "en");
    assert.equal(next.replaced, null);
    next.part("翻译成").onChange("zh-Hans");
    await settle();
    assert.deepEqual(next.replaced, { ここ好き: "译4个字" });
    assert.equal(next.chats.length, 0);
  },

  async "nothing of one film reaches the next"() {
    const p = new Player(translate);
    p.subtitle(cues(300));
    p.tap("翻译");
    await until(() => p.added.length > 0);
    p.film = "s/2"; p.tracks = [];
    await p.event("willLoad");
    const added = p.added.length;
    await p.event("started");
    assert.equal(p.added.length, added);
    assert(!p.running);
  },

  async "names stay the same between batches"() {
    const p = new Player(translate), source = cues(120);
    source[2].text = "Maomao is here"; source[14].text = "Maomao, wait"; source[70].text = "Where is Maomao";
    p.subtitle(source);
    const good = p.answer;
    p.answer = (lines) => ({ ...good(lines), names: lines["3"] ? { Maomao: "猫猫" } : { Maomao: "毛毛" } });
    p.tap("翻译");
    await p.finish();
    // Also those that are asked for right after the first.
    for (const line of ["15", "71"]) assert.deepEqual(p.chats.find((chat) => chat.lines[line]).names, { Maomao: "猫猫" });
    const other = p.chats.filter((chat) => chat.lines["115"]);
    assert(other.length && other.every((chat) => !chat.names.Maomao), "only names that occur");
  },

  async "the source stays the one that was translated"() {
    const make = (kept) => {
      const p = new Player(translate, kept);
      p.subtitle(cues(20), { title: "Signs", selected: false });
      p.subtitle(cues(200, 1), { title: "Dialogue", selected: true });
      return p;
    };
    const p = make();
    p.tap("翻译");
    await until(() => p.added.length > 0);
    assert.equal(p.part("字幕").selected, "2");
    p.tap("取消");
    await p.finish();
    assert.equal(p.part("字幕").selected, "2");
    p.tap("继续翻译");
    await p.finish();
    assert.deepEqual(p.last.cues.map((cue) => cue.start), cues(200, 1).map((cue) => cue.start));

    const next = make(p.kept);
    await next.event("started");
    assert.equal(next.part("字幕").selected, "2");
    next.part("重新翻译");
    // The viewer's own choice counts more.
    next.part("字幕").onChange("1");
    assert.equal(next.part("字幕").selected, "1");
    next.part("翻译");
  },

  async "a cancel doesn't wait for a subtitle that is still being read"() {
    const p = new Player(translate);
    let arrive;
    p.reading = new Promise((ok) => { arrive = ok; });
    p.subtitle(cues(20));
    p.tap("翻译");
    await settle();
    p.tap("取消");
    await settle();
    assert(!p.running, "free at once");
    p.part("翻译");
    arrive();
    await settle();
    assert.equal(p.chats.length + p.added.length, 0, "what arrives late is ignored");
  },

  async "what is paid for is kept while it goes on"() {
    const p = new Player(translate);
    p.subtitle(cues(100));
    p.comments = Array.from({ length: 150 }, (_, i) => ({ text: `すごい${i}`, count: 200 - i }));
    p.part("同时翻译弹幕").onChange(true);
    const answer = (lines) => ({ lines: Object.fromEntries(Object.entries(lines).map(([n, text]) => [n, "译" + text.replace(/\D/g, "")])) });
    let subtitles = 0, comments = 0;
    // The app is quit in the middle: these never answer.
    p.answer = (lines, asked) => (asked.before ? ++subtitles > 2 : ++comments > 1) ? new Promise(() => {}) : answer(lines);
    p.tap("翻译");
    await until(() => subtitles > 2 && comments > 1);
    await settle();

    const next = new Player(translate, p.kept);
    next.subtitle(cues(100));
    next.comments = p.comments;
    next.answer = answer;
    await next.event("started");
    next.tap("翻译");
    await next.finish();
    const asked = (line) => next.chats.filter((chat) => Boolean(chat.before) === line).reduce((sum, chat) => sum + Object.keys(chat.lines).length, 0);
    assert.equal(asked(false), 90);
    assert(asked(true) < 70, `${asked(true)} of 100 again, two batches were done`);
  },

  async "words and longer lines that come back are worded the same"() {
    const p = new Player(translate), source = cues(80);
    source[1].text = "The reactor is overloading again, Captain"; source[60].text = "The reactor is overloading again, Captain!";
    source[3].text = "I know."; source[61].text = "I know."; source[62].text = "Is the Captain here?";
    p.subtitle(source);
    p.answer = (lines) => ({ lines: Object.fromEntries(Object.entries(lines).map(([n]) => [n, `第${n}句的译文。`])), names: lines["2"] ? { Captain: "舰长" } : {} });
    p.tap("翻译");
    await p.finish();
    const texts = p.last.cues.map((cue) => cue.text);
    assert.equal(texts[1], "第2句的译文");
    assert.equal(texts[60], "第2句的译文！", "the mark at the end is its own");
    assert.notEqual(texts[3], texts[61], "short lines mean something else each time");
    assert("Captain" in p.chats[0].terms, "not crowded out by everyday words");
    assert.equal(p.chats.find((chat) => chat.lines["63"]).names.Captain, "舰长");
    assert(p.chats.slice(1).every((chat) => !chat.terms?.Captain), "asked once");
  },

  async "lines break only where they must, and at a mark"() {
    const p = new Player(translate);
    p.subtitle(cues(5));
    const given = ["你为什么不承认\n你害怕了？", "这句话实在太长了，\n一行无论如何也放不下，\n所以要换行。", "- 你好\n- 再见", "这一句没有任何标点\n而且实在太长了所以只好让播放器自己换行", "我爱 New\nYork"];
    p.answer = (lines) => ({ lines: Object.fromEntries(Object.keys(lines).map((n) => [n, given[n - 1]])) });
    p.tap("翻译");
    await p.finish();
    assert.deepEqual(p.last.cues.map((cue) => cue.text), ["你为什么不承认你害怕了？", "这句话实在太长了，\n一行无论如何也放不下，所以要换行", "- 你好\n- 再见",
      "这一句没有任何标点而且实在太长了所以只好让播放器自己换行", "我爱 New York"]);
  },

  async "no full stop at the end of a line, also in what was stored before"() {
    const given = ["我知道。", "真的？", "等等……", "不！", "他说。然后走了。", "“走吧。”", "我说啊，", "其实——", "。。。"], source = cues(9);
    source[0].text = "分かった。";
    const answer = (lines) => ({ lines: Object.fromEntries(Object.entries(lines).map(([n, text]) => [n, text === "いいね。" ? "真好。" : given[n - 1]])) });
    const wanted = ["我知道", "真的？", "等等……", "不！", "他说。然后走了", "“走吧。”", "我说啊，", "其实——", "。。。"];
    const p = new Player(translate);
    p.subtitle(source);
    p.comments = [{ text: "いいね。", count: 1 }];
    p.part("双语").onChange(true);
    p.part("同时翻译弹幕").onChange(true);
    p.answer = answer;
    p.tap("翻译");
    await p.finish();
    assert.deepEqual(p.last.cues.map((cue) => cue.text), wanted);
    assert.equal(p.last.cues[0].note, "分かった。", "the original keeps its own");
    assert.deepEqual(p.replaced, { "いいね。": "真好" });
    // Stored as it was answered, so older results are shown without it, too.
    assert([...p.kept.cache.values()].some((value) => value.includes("我知道。")));
    const next = new Player(translate, p.kept);
    next.comments = p.comments;
    await next.event("started");
    assert.equal(next.chats.length, 0);
    assert.deepEqual(next.last.cues.map((cue) => cue.text), wanted);
    assert.deepEqual(next.replaced, { "いいね。": "真好" });

    const english = new Player(translate);
    english.subtitle(cues(1));
    english.part("翻译成").onChange("en");
    english.answer = () => ({ lines: { 1: "I know." } });
    english.tap("翻译");
    await english.finish();
    assert.equal(english.last.cues[0].text, "I know.");
  },

  async "pictures are refused, and it says where to fill in the service"() {
    const p = new Player(translate);
    p.subtitle([], { text: false, title: "PGS" });
    assert.match(p.words(), /只有图片字幕，无法翻译/);
    assert(p.part("翻译").disabled);
    assert(p.part("字幕").options[0].disabled);
    p.subtitle(cues(2));
    assert.doesNotMatch(p.words(), /图片字幕/);
    p.status = { chat: false, transcribe: false };
    assert.match(p.words(), /设置 → AI 服务/);
  },

  async "comments: only what needs it, most frequent first, originals on failure"() {
    const p = new Player(translate);
    p.subtitle(cues(3));
    p.comments = [{ text: "哈哈哈哈", count: 90 }, { text: "233333", count: 80 }, { text: "好看", count: 70 }, { text: "かわいい", count: 2 },
      { text: "ここ好き", count: 9 }, { text: "だめ", count: 1 }];
    p.part("同时翻译弹幕").onChange(true);
    p.answer = (lines) => ({ lines: Object.fromEntries(Object.entries(lines).map(([n, text]) => [n, text === "だめ" ? "" : "译:" + text.length])) });
    p.tap("翻译");
    await p.finish();
    assert.deepEqual(Object.values(p.chats.find((chat) => Object.values(chat.lines).includes("ここ好き")).lines), ["ここ好き", "かわいい", "だめ"]);
    assert.equal(p.replaced["ここ好き"], "译:4");
    assert(!("だめ" in p.replaced) && !("好看" in p.replaced));
    p.part("同时翻译弹幕").onChange(false);
    assert.equal(p.replaced, null);
  },

  async "comments are judged one by one"() {
    const p = new Player(translate);
    p.subtitle(cues(3));
    const given = { かわいすぎる: "实在太可爱了", 可愛すぎる: "实在太可爱了", なにこれ: "", ここ好き: "喜欢这里", 神回だった: "神回", やばいよ: "不得了" };
    p.comments = Object.keys(given).map((text, i) => ({ text, count: 9 - i }));
    p.part("同时翻译弹幕").onChange(true);
    p.answer = (lines) => ({ lines: Object.fromEntries(Object.entries(lines).map(([n, text]) => [n, given[text] ?? "译" + text])) });
    p.tap("翻译");
    await p.finish();
    const { なにこれ: _, ...rest } = given;
    assert.deepEqual(p.replaced, rest);
  },

  async "macOS translates: nothing goes to a model, every line keeps its place"() {
    const p = new Player(translate), source = cues(150);
    source[3].text = "first half\nsecond half";
    source[4].text = "- one\n- two";
    p.status = { chat: false, translate: true };
    p.subtitle(source);
    p.comments = [{ text: "so good", count: 2 }];
    p.part("同时翻译弹幕").onChange(true);
    p.tap("翻译");
    await p.finish();
    assert.equal(p.chats.length, 0);
    assert.equal(p.last.title, "简体中文 · 系统翻译");
    assert.deepEqual(p.last.cues.map(({ start, end }) => [start, end]), source.map(({ start, end }) => [start, end]));
    assert.equal(p.last.cues[0].text, "系" + source[0].text);
    assert(p.systemAsked.some(({ texts }) => texts.includes("first half second half")));
    assert.match(p.last.cues[4].text, /^系- one\s*系- two$/);
    assert.deepEqual(p.replaced, { "so good": "系so good" });
    p.part("重新翻译");
    // It comes back after a relaunch, and a model starts from nothing of it.
    const next = new Player(translate, p.kept);
    next.status = { chat: false, translate: true };
    next.subtitle(source);
    await next.event("started");
    assert.equal(next.last.title, "简体中文 · 系统翻译");
    next.status = { chat: true, translate: false };
    next.tap("翻译");
    await next.finish();
    assert.equal(next.last.title, "简体中文 · AI 翻译");
    assert(next.last.cues.every(({ text }) => !text.startsWith("系")));
  },

  async "macOS translates: a subtitle in that language already"() {
    const p = new Player(translate);
    p.status = { chat: false, translate: true };
    p.spoken = "zh-Hans";
    p.subtitle(cues(5));
    p.tap("翻译");
    await p.finish();
    assert.match(p.words(), /字幕已经是简体中文/);
    assert.equal(p.added.length, 0);
  },

  async "speech: from the viewer to the end, then the beginning, all of it once"() {
    const p = new Player(speech);
    p.position = 500;
    p.hear = ({ from }, to) => {
      const cut = to >= p.duration ? to : to - 7.5, segments = [];
      for (let t = Math.ceil(from / 5) * 5; t < cut; t += 5) segments.push({ start: t, end: t + 2, text: `せりふ${t}番`, noSpeech: 0, quiet: false });
      return { to: cut, segments };
    };
    p.tap("识别");
    await p.finish();
    assert.equal(p.heard[0].from, 498);
    assert.equal(p.heard[0].length, 60);
    assert(p.heard.length <= 8, `${p.heard.length} requests`);
    assert.deepEqual(p.last.cues.map((cue) => cue.start), Array.from({ length: 200 }, (_, i) => i * 5));
    assert.equal(p.last.language, "ja");
    assert.match(p.heard[1].prompt, /番/);
    assert.match(p.words(), /音轨：日语/);
    p.part("重新识别");

    const next = new Player(speech, p.kept);
    await next.event("started");
    assert.equal(next.heard.length, 0);
    assert.equal(next.last.cues.length, 200);

    // Another language is another result, and asking for the first one again costs nothing.
    next.part("对白语言").onChange("en");
    next.hear = ({ from }) => ({ segments: [{ start: from + 1, end: from + 3, text: "hello " + from, noSpeech: 0, quiet: false }] });
    next.tap("识别");
    await next.finish();
    assert.equal(next.last.language, "en");
    const heard = next.heard.length;
    next.part("对白语言").onChange("");
    next.tap("识别");
    await next.finish();
    assert.equal(next.heard.length, heard);
    assert.equal(next.last.cues.length, 200);
    // Heard again and canceled: the old lines stay where nothing new is.
    next.tap("重新识别");
    await until(() => next.heard.length > heard);
    next.tap("取消");
    await next.finish();
    assert(next.last.cues.length >= 180, String(next.last.cues.length));
    next.part("重新识别");
  },

  async "speech: a cancel keeps what was heard, another track starts over"() {
    const p = new Player(speech);
    p.hear = ({ from }) => ({ segments: [{ start: from + 1, end: from + 3, text: `line at ${from}`, noSpeech: 0, quiet: false }] });
    p.tap("识别");
    await until(() => p.heard.length >= 3);
    p.tap("取消");
    await p.finish();
    p.heard = [];
    p.tap("继续识别");
    await p.finish();
    assert(p.heard[0].from >= 300);
    assert.equal(p.last.cues[0].text, "line at 0");

    const q = new Player(speech);
    q.hear = ({ from }) => ({ track: "A", segments: [{ start: from + 1, end: from + 3, text: "from A", noSpeech: 0, quiet: false }] });
    q.tap("识别");
    await until(() => q.heard.length >= 2);
    q.tap("取消");
    await q.finish();
    q.hear = ({ from }) => ({ track: "B", segments: [{ start: from + 1, end: from + 3, text: `from B ${from}`, noSpeech: 0, quiet: false }] });
    q.tap("继续识别");
    await q.finish();
    assert(q.last.cues.every((cue) => cue.text.startsWith("from B")));
    assert.equal(q.last.cues[0].start, 1);
  },

  async "speech: nothing invented, repeated, overlapping or endless"() {
    const p = new Player(speech);
    p.duration = 100;
    const say = (start, end, text, quiet = false, noSpeech = 0.1) => ({ start, end, text, quiet, noSpeech });
    p.hear = () => ({ done: true, to: 100, segments: [
      say(1, 3, "ご視聴ありがとうございました。", true, 0.3), say(5, 7, "え？", true, 0.9), say(8, 10, "行こう"), say(8.2, 10.2, "行こう。"),
      say(12, 13, "待って"), say(13, 14, "待って"), say(14, 15, "待って"), say(15, 16, "待って"), say(16, 17, "待って"),
      say(20, 24, "あ、雨だ"), say(23, 26, "帰ろう"), say(30, 60, "うん"),
      say(62, 76, "これはとても長い台詞で、途中に読点があって、まだまだ続いて、字幕の一行にはとても入りきらない。だから分けないと、読めないんだ。"),
      say(80, 82, "ありがとう"), say(85, 95, "ララ".repeat(60)),
      // Over music: said twice or very doubtful is made up, doubtful once is not, and shouting twice is speech.
      say(17.2, 17.9, "チッ", false, 0.7), say(18.4, 19, "チッ", false, 0.7), say(26.5, 27.5, "さあ行け", false, 0.9),
      say(28, 29, "なに", false, 0.7), say(77, 78, "くそ", false, 0.5), say(78.5, 79.5, "くそ", false, 0.5), say(97, 97.2, "うそ"),
    ] });
    p.tap("识别");
    await p.finish();
    const { cues: out } = p.last, all = out.map((cue) => cue.text);
    assert(!all.some((text) => /視聴|え？|チッ|さあ行け/.test(text)), "invented lines");
    assert(all.includes("なに") && all.filter((text) => text === "くそ").length === 2, "real lines stay");
    assert(out.find((cue) => cue.text === "うそ").end >= 98, "long enough to read");
    assert.equal(all.filter((text) => /行こう/.test(text)).length, 1);
    assert.equal(all.filter((text) => text === "待って").length, 3);
    assert(all.includes("ありがとう"), "a plain thank you is speech");
    assert(out.find((cue) => cue.text === "うん").end <= 34);
    assert(all.every((text) => text.length <= 60) && all.filter((text) => /[台字分読]/.test(text)).length >= 2);
    out.forEach((cue, i) => { assert(cue.end > cue.start); if (i) assert(cue.start >= out[i - 1].end - 1e-9); });
  },

  async "speech: a film without a length is not taken for heard"() {
    const p = new Player(speech);
    p.duration = 0;
    p.tap("识别");
    await settle();
    assert.match(p.words(), /影片长度未知/);
    assert.equal(p.kept.cache.size, 0);
    p.duration = 100;
    p.hear = ({ from }) => ({ segments: [{ start: from + 1, end: from + 3, text: `line at ${from}`, noSpeech: 0, quiet: false }] });
    p.tap("识别");
    await p.finish();
    assert(p.last.cues.length > 0);
  },

  async "speech: a host that doesn't move on is not asked forever"() {
    const p = new Player(speech);
    p.hear = ({ from }) => ({ to: from, silent: true, segments: [] });
    p.tap("识别");
    await p.finish();
    assert(p.heard.length <= 8);
    assert.match(p.words(), /没有听到对白/);
  },

  async "speech: says what recognises it, and when a model has to come first"() {
    const p = new Player(speech);
    assert.doesNotMatch(p.words(), /在本机识别|在线服务/, "an older Aroha doesn't tell");
    p.status = { transcribe: true, translate: false, local: false };
    assert.match(p.words(), /在线服务/);
    p.status.local = [];
    assert.match(p.words(), /在本机识别.*40 MB/);
    p.status.local = ["en", "ru"];
    assert.match(p.words(), /声音不上传/);
    p.part("对白语言").onChange("ja");
    assert.match(p.words(), /40 MB/, "the model of another language doesn't help");
    p.status = { transcribe: false, translate: false };
    assert.match(p.words(), /本机识别/);
    p.status = { transcribe: false };
    assert.match(p.words(), /未填写识别模型/, "2.3 can't do it itself");
  },

  async "speech: a model being downloaded is shown, then what was heard"() {
    const p = new Player(speech), seen = [];
    p.hear = async ({ from }) => {
      if (from === 0) {
        for (const download of [0.25, undefined]) {
          p.status = { ...p.status, download };
          await settle();
          seen.push(p.words().match(/正在下载识别模型 \d+%|正在识别/)?.[0]);
        }
      }
      return { segments: [{ start: from + 1, end: from + 3, text: `line at ${from}`, noSpeech: null, quiet: false }] };
    };
    p.tap("识别");
    await p.finish();
    assert.deepEqual(seen, ["正在下载识别模型 25%", "正在识别"]);
    p.part("重新识别");
  },
};

for (const [name, check] of Object.entries(checks)) {
  try { await check(); } catch (error) {
    console.error("FAIL " + name);
    throw error;
  }
}
console.log(`PASS subtitle modules (${Object.keys(checks).length} scenarios)`);
