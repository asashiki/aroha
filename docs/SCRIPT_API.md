# Aroha 脚本接口 v1

本文规定脚本能用什么，以及各平台的 Aroha（下称「宿主」）必须怎么做。发布步骤和 manifest 完整字段见 [MODULES.md](MODULES.md)。

一个模块是一个文件夹：`manifest.json` 加 `main.js`。`main.js` 是一个 UTF-8 文件，最大 1 MiB。宿主只提供标准 JavaScript 和本文的接口，没有 DOM、Node、`import` 和浏览器的 `fetch`。最小示例见 [hello](../Examples/hello.arohaplugin)。

## 版本与能力

| 字段 | 含义 |
|---|---|
| `version` | 模块自己的版本，点分数字 |
| `apiVersion` | 接口版本，现在是 `1` |
| `requires` | 缺了就不能用的能力，宿主不支持时拒绝安装 |
| `platforms` | 适用平台：`macos` `ios` `android` `windows` `linux`，省略表示不限 |
| `minAppVersion` | 最低 Aroha 版本，省略表示不限 |

能力名：`settings` `fetch` `playback` `menu` `overlay.text` `tracks` `markers` `mpv` `video.filters`。

可有可无的能力在脚本里判断：`aroha.capabilities.includes("markers")`。接口版本是 `aroha.apiVersion`，清单内容是 `aroha.manifest`。

`requires` 只说明兼容性，不授予权限。能访问哪些网站只看 `hosts`。

## 联网

### 声明

```json
"hosts": ["api.example.com", "config:server"]
```

| 写法 | 能访问 |
|---|---|
| `api.example.com` | 这个域名，只能用 HTTPS，端口 443 |
| `api.example.com:8443` | 同上，端口 8443 |
| `config:server` | 用户在设置项 `server` 里填的地址，可以是 HTTP、局域网或本机 |

- 最多 16 项。子域名逐个写，不支持通配符、IP 和路径。
- 没有 `hosts` 就不能联网。
- `config:` 指向的设置项必须是 `text` 类型，不能有默认值。

### 宿主必须做到

1. 每次请求和每一次重定向都核对 `hosts`。协议、主机、端口全部一致才放行，否则取消请求并让 Promise 失败，不把 3xx 交给脚本。
2. 声明的域名在连接前先解析。只要有一个地址属于本机、局域网、链路本地或保留网段，就拒绝。IPv6 里内嵌的 IPv4 也要取出来判断。
3. 声明的域名只用 HTTPS，由系统校验证书。
4. 能拿到实际连接的地址时再核对一次，是内部地址就丢弃响应。
5. 请求方法和请求头的名字只能由字母、数字和 ``!#$%&'*+-.^_`|~`` 组成（RFC 9110 的 token），否则让 Promise 失败。换行会让一个请求变成两个，第二个没人检查。请求头的值只能是 ASCII，其他文字由脚本自己编码。不支持 `CONNECT`、`TRACE` 和 `TRACK`。
6. 忽略脚本设置的 `Host`、`Connection`、`Content-Length`、`Transfer-Encoding`、`Upgrade` 和 `Proxy-*` 请求头。
7. 不保存 Cookie 和缓存。响应最大 10 MB。
8. 脚本给的任何网址都走同一条受限通道，包括字幕。不能把网址直接交给播放器内核：内核会自己跟随重定向，还可能带上媒体服务器的登录信息。
9. 下载的字幕要先按[下面的格式](#外挂字幕)检查。内核会按内容猜格式，伪装成字幕的播放列表或 SDP 能让它自己去联网。
10. 脚本传来的值先在脚本一侧转成字符串、数字或 JSON，再交给宿主。循环引用、超深嵌套、会抛错的 getter 和 `toString` 都不能让应用退出，处理异常时也不能再次进入脚本。

**解析结果中途变化**：检查时返回公网地址、连接时换成内网地址，靠第 3 条挡住。内网设备拿不出该域名的证书，握手就会失败，这时还没有发出请求的路径、请求头和内容。

**代理**：`198.18.0.0/15` 和 `fc00::/18` 要放行。代理工具常把所有域名解析到这里，局域网不使用它们，由证书校验把关。本地解析不出域名时，系统有代理就交给代理，没有代理就失败。

### 用户自己填的地址

```json
"hosts": ["config:server"],
"config": [
  { "key": "server", "title": "服务器地址", "type": "text", "help": "例如 http://192.168.1.2:7789" }
]
```

```js
const server = aroha.settings.get("server");   // "http://192.168.1.2:7789"，没填时是 ""
if (server) {
  const r = await aroha.fetch(server + "/api/status");
}
```

- 只放行这个地址的协议、主机和端口，跳转到别处同样拦截。
- 宿主会补上缺少的 `http://`，去掉末尾的 `/`。
- 只有用户能改。脚本写入这个设置项无效，宿主要把它存在脚本写不到的地方。

## 设置

`aroha.settings.get(key)` 返回保存的值或 manifest 里的默认值，都没有时是 `undefined`。`aroha.settings.set(key, value)` 保存值，传 `null` 清除。

- key 只能用字母、数字、`_` 和 `-`，最长 80 个字符。`enabled` 是保留字。
- 值要能用 JSON 表示。`number` 和 `slider` 类型的设置项只接受绝对值小于 10¹² 的数字。写不进去时保留原来的值。
- 每个模块只能读写自己的设置。
- `secret` 类型的值，v1 脚本读不到。

## 请求

```js
const r = await aroha.fetch(url, { method: "POST", headers: { "X-Key": "…" }, body: { a: 1 } });
// r.status 数字，r.text 字符串，r.headers 键为小写的对象
```

`body` 可以是字符串，也可以是对象（按 JSON 发送，`Content-Type` 自己设）。4xx、5xx 正常返回，由脚本判断。超时、被拦截、断网时 Promise 失败，错误是一段文字。

停用模块时，宿主取消所有进行中的请求。

## 播放事件

`aroha.onPlayback(fn)`，按 `e.type` 区分：

| `type` | 时机 | 附带 |
|---|---|---|
| `willLoad` | 准备加载 | 影片信息、`position` |
| `started` | 开始播放 | 影片信息、`position` `duration` `width` `height` `fps` `hdr` |
| `tick` | 每秒一次 | `position` `duration` |
| `seeked` | 跳转后 | `position` |
| `paused` | 暂停或继续 | `paused` `position` |
| `speed` | 改倍速 | `speed` |
| `nearlyFinished` | 播到 90% | 影片信息、`position` |
| `ended` | 结束或停止 | 影片信息、`position` `completed` |

影片信息有 `title`、`subtitle` 和 `item`。`item` 含 `serverId` `id` `kind` `title` `providerIds`，剧集另有 `seriesTitle` `season` `episode`，还可能有 `year` `originalTitle` `runtime`。没有的字段会省略。不是从媒体服务器播放时没有 `item`，改为 `file`，即本地路径或网址。

新一集开始时清掉上一集的状态。加载失败时可能没有 `started`。

## 播放控制

- 只读：`aroha.player.position` `duration` `paused` `speed` `playing` `title`
- 操作：`aroha.player.seek(秒)` `play()` `pause()`。宿主把跳转限制在 0 到 10⁹ 秒之间。

## 菜单、提示、浮层

```js
aroha.menu.add({ id: "hello", title: "打个招呼", symbol: "hand.wave", placement: "both" }, () => {
  aroha.toast("你好");
});
aroha.overlay.text("now", "第 3 集");   // 传 null 移除
```

- `placement`：`more`（更多菜单）、`context`（右键菜单）、`both`。
- `symbol` 用 SF Symbols 的名字，其他平台换成相近的图标。
- `aroha.log(...)` 和 `console.log(...)` 写入应用日志。
- `setTimeout(fn, 毫秒)` 和 `clearTimeout(id)` 可用。

## 外挂字幕

```js
aroha.tracks.provide(async (info) => [
  { url: "https://subs.example.com/1.ass", title: "简体", language: "chi", select: true }
]);
```

- 每次加载影片时询问，参数是影片信息。12 秒内没有结果就继续播放。
- 网址受 `hosts` 限制。宿主先下载，检查通过后再把文件交给播放器。
- 每次最多 16 条，每条最大 10 MB。不支持音轨。

宿主只接受这几种开头，不符合就丢弃：

| 格式 | 开头 |
|---|---|
| ASS、SSA | 第一行正好是 `[Script Info]` |
| SRT | 第一行是序号，第二行是完整的 `00:00:01,000 --> 00:00:02,000` |
| WebVTT | `WEBVTT`，后面是空格、制表符或换行 |

- 可以带 UTF-8 BOM。ASS 和 SRT 也可以是带 BOM 的 UTF-16。
- 任何一行以 `c=IN IP` 开头的文件都要拒绝。

## 片头片尾

`aroha.markers.provide(fn)`，返回数组或 Promise。时间按片源的秒计算，与倍速无关。

```js
aroha.markers.provide(async ({ item, duration, missing }) => {
  // item.kind, item.seriesTitle, item.season, item.episode,
  // item.providerIds, item.seasonProviderIds（可能没有）
  if (!missing.includes("intro") || duration <= 94) return [];
  return [{ kind: "intro", start: 4, end: 94 }];
});
```

- 只在用户打开了自动跳过、并且这一集缺少可靠标记时询问。`missing` 是 `intro` 和 `credits` 中缺的那些。
- 宿主检查时间范围，并确认还在播同一集。片源自带的标记优先。6 秒内没有结果就照常播放。
- 倒计时和跳转由宿主负责。

[AniSkip](../modules/aniskip.arohaplugin) 是完整例子：依次用用户填的季映射、本季和单集的 MAL 编号匹配，只发送 MAL 编号、集号和缺少的类型，时长相差超过 2 秒或长度超过 240 秒的区间不用。季映射写成 `系列名#季号=MAL编号`，多条用分号分隔。`node Examples/check-markers.mjs` 用模拟响应检查这个脚本。

## 画面滤镜

需要能力 `video.filters`。只能在脚本启动时注册，每个模块最多 12 个。

```js
aroha.filters.add({
  id: "muted",
  title: "淡彩",
  note: "保留六成色彩饱和度",
  shader: `//!HOOK MAIN
//!BIND HOOKED

vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    float y = dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
    return vec4(mix(vec3(y), c.rgb, 0.6), c.a);
}
`
});
```

- `id` 在模块内唯一，匹配 `^[a-z][a-z0-9_-]{0,39}$`，更新时不要改。
- `title` 最多 24 个字符，`note` 可省略，最多 200 个。
- `shader` 是最大 64 KiB 的 mpv GLSL，定义 `vec4 hook()`。指令只能是 `//!HOOK MAIN` 和 `//!BIND HOOKED`，可以加 `//!DESC`，不能用 `#include`。
- 停用或卸载时，宿主撤掉这些滤镜。

完整例子见[动漫滤镜](../modules/filters.arohaplugin)。

## mpv

需要能力 `mpv`，只有用 mpv 播放的宿主才有。想跨平台就不要用。

- `aroha.player.command([...])`：`seek` `cycle` `add` `show-text` `sub-add` `sub-reload`。`sub-add` 的网址同样受 `hosts` 限制，由宿主先下载。
- `aroha.player.setProperty(name, value)`：`pause` `speed` `volume` `mute` `sid` `secondary-sid` `aid` `vid` `sub-visibility` `sub-delay` `sub-scale` `sub-pos` `audio-delay` `ab-loop-a` `ab-loop-b` `loop-file` `brightness` `contrast` `saturation` `gamma` `hue` `video-aspect-override` `video-zoom` `video-rotate`。
- 其他命令和属性一律忽略并记入日志。

## 出错与停用

脚本抛出的错误只进日志，不影响播放。启动时出错则安装或更新取消，保留原来的版本。停用后，宿主移除模块的菜单、浮层、字幕和片段提供方、滤镜、定时器和临时文件。

## macOS 版

- 用 JavaScriptCore 运行，脚本在主线程执行，长循环会卡住界面。
- 滤镜在「画面 → 滤镜」里选择，需要先启用「Aroha 超分与补帧」。
- 用户填的地址是 IP、`localhost` 或 `.local` 名字时，可以用 HTTP。普通域名必须用 HTTPS，否则系统会拒绝（错误 -1022）。
- 运行 `swift run --package-path Examples/script-check` 检查脚本运行时、访问限制和字幕，不需要联网。
