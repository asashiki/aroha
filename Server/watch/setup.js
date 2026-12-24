// For whoever runs the server on Cloudflare, see section 13 of docs/WATCH_PROTOCOL.md:
//   node setup.js deploy | usage | relay | secrets
// The account comes from .env, the keys from the macOS keychain (service aroha-watch). No key is printed, written to a
// file or given to a program as an argument.
import { spawn, spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { setTimeout as sleep } from "node:timers/promises";
import { parseEnv } from "node:util";
import { cloudflare } from "./relay.js";

const PATIENCE = 15_000; // ms for one answer
const LOOK = 15_000; // between two looks at the usage
const LOOKS = 20;

let said; // the last answer, shown when it was not what we need

const [name, ...options] = process.argv.slice(2);
const step = { deploy, usage, relay, secrets }[name];
if (!step) stop("用法：node setup.js deploy、usage、relay 或 secrets");
const account = accountOf();
await step();

/** Without an account in .env, wrangler would take whichever one the login has. */
function deploy() {
  if (!wrangler(["deploy", ...options])) stop("没有完成。请看上面的报错。");
}

/** Reads the usage with the server's own code. */
async function usage() {
  const { total, day, users } = await figures(api(keys()));
  console.log(`查得到用量。最近 31 天 ${mb(total)}，今天 ${mb(day)}。`);
  for (const [user, bytes] of users) console.log(`  ${user}  ${mb(bytes)}`);
}

/** Sends real data through the relay, from this computer to itself, and waits until the usage shows it. */
async function relay() {
  const cf = api(keys());
  const minted = await attempt(cf.mint(PATIENCE));
  if (!minted) stop(`没有拿到凭据，TURN key 的 ID 或密钥不对。Cloudflare 回答：${said}`);
  const { bytes, problem } = await inBrowser(minted);
  if (!bytes) stop(`中继没有传成：${problem}`);

  console.log(`经过中继传了 ${mb(bytes)}。正在等用量出现，最多 ${(LOOK * LOOKS) / 60_000} 分钟……`);
  for (let i = 0; i < LOOKS; i++) {
    await sleep(LOOK);
    const counted = (await attempt(cf.usage(Date.now(), PATIENCE)))?.users.get(minted.username);
    if (counted) return console.log(`成功：用量里有这一次，${mb(counted)}。可以做下一步。`);
  }
  await figures(cf); // when it cannot be read at all, that is what has to be said
  stop("用量里没有这一次。先不要设密钥，否则中继的用量没有人管。");
}

/** Hands the keys to wrangler, one after the other. On the first run the relay opens with the last one. */
async function secrets() {
  const all = Object.entries(keys());
  await figures(api(Object.fromEntries(all)));
  for (const [i, [key, value]] of all.entries()) {
    if (wrangler(["secret", "put", key], value)) continue;
    stop(`${key} 没有设好，已停下，${i ? `只改了前面 ${i} 项` : "一项都没有改"}。中继以前开着的话，现在可能还在用旧的值。`
      + "请再执行一次这条命令。还是不行，就做说明里的「紧急关闭」。");
  }
  console.log("四项都设好了。中继已经打开，除非 wrangler.toml 里的 RELAY_LIMIT_GB 是 0。");
}

function accountOf() {
  let id;
  try {
    id = parseEnv(readFileSync(`${import.meta.dirname}/.env`, "utf8")).CLOUDFLARE_ACCOUNT_ID;
  } catch {
    stop("没有 .env 文件，已停下，什么都没有发出去。请先做「只为这个文件夹登录」那一步。");
  }
  if (!/^[0-9a-f]{32}$/.test(id)) stop(".env 里的账号 ID 不对，已停下，什么都没有发出去。它应该是 32 位数字和小写字母。");
  // Wrangler prefers all of these to the login of this folder.
  const other = ["CLOUDFLARE_API_TOKEN", "CF_API_TOKEN", "CLOUDFLARE_API_KEY", "CF_API_KEY"].find((key) => process.env[key])
    ?? ((process.env.CLOUDFLARE_ACCOUNT_ID || id) !== id && "CLOUDFLARE_ACCOUNT_ID");
  if (other) stop(`终端里设了 ${other}，可能是另一个账号的。已停下，什么都没有发出去。请执行 unset ${other}，再试一次。`);
  return id;
}

function keys() {
  const found = { ACCOUNT_ID: account };
  for (const key of ["TURN_KEY_ID", "TURN_KEY_API_TOKEN", "ANALYTICS_TOKEN"]) {
    const { stdout } = spawnSync("security", ["find-generic-password", "-s", "aroha-watch", "-a", key, "-w"], { encoding: "utf8" });
    found[key] = stdout?.trim() || stop(`钥匙串里没有 ${key}，已停下，什么都没有发出去。`);
  }
  return found;
}

function api(all) {
  return cloudflare({ ...process.env, ...all }, async (...request) => {
    const response = await fetch(...request);
    said = `${response.status} ${(await response.clone().text()).slice(0, 500)}`;
    return response;
  });
}

async function figures(cf) {
  return (await attempt(cf.usage(Date.now(), PATIENCE))) ?? stop(`查不到用量，已停下。Cloudflare 回答：${said}`);
}

function attempt(answer) {
  return answer.catch(({ message }) => {
    said = message;
    return null;
  });
}

function wrangler(args, input) {
  const { status } = spawnSync("npx", ["wrangler@4.177.0", ...args], {
    cwd: import.meta.dirname,
    env: { ...process.env, CLOUDFLARE_ACCOUNT_ID: account },
    input,
    stdio: [input ? "pipe" : "inherit", "inherit", "inherit"],
  });
  return status === 0;
}

/** relay-check.html needs a browser: `{ bytes }` or `{ problem }`. */
function inBrowser({ urls, username, credential }) {
  return new Promise((resolve) => {
    const server = createServer(async (request, response) => {
      if (request.url === "/servers") return response.end(JSON.stringify([{ urls, username, credential }]));
      if (request.method !== "POST") {
        return response.setHeader("Content-Type", "text/html; charset=utf-8").end(readFileSync(`${import.meta.dirname}/relay-check.html`));
      }
      let text = "";
      for await (const chunk of request) text += chunk;
      response.end();
      server.close();
      resolve(JSON.parse(text));
    });
    server.listen(0, "127.0.0.1", () => {
      const address = `http://127.0.0.1:${server.address().port}/`;
      console.log(`浏览器会打开一个页面，传一分钟数据。没有打开的话，自己打开 ${address}`);
      spawn("open", [address], { stdio: "ignore" }).on("error", () => {});
    });
  });
}

function mb(bytes) {
  return `${(bytes / 1e6).toFixed(1)} MB`;
}

function stop(why) {
  console.error(why);
  process.exit(1);
}
