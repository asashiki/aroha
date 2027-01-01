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

能力名：`settings` `fetch` `playback` `menu` `overlay.text` `tracks` `markers` `mpv` `video.filters` `pages` `service` `ai` `subtitles` `danmaku` `cache` `actions` `skins` `player.buttons` `home` `detail`。

可有可无的能力在脚本里判断：`aroha.capabilities.includes("markers")`。接口版本是 `aroha.apiVersion`，清单内容是 `aroha.manifest`。

`requires` 只说明兼容性，不授予权限。能访问哪些网站只看 `hosts`，能读到哪些记录只看 `access`，能用哪个程序只看 `service`，能不能用 AI 服务只看 `ai`。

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

## 读取记录

### 声明

```json
"access": ["library", "history"]
```

| 值 | 能读到 | 安装前显示给用户 |
|---|---|---|
| `library` | 在追哪些作品 | 能看到你在追的作品 |
| `history` | 看过什么、什么时候看的、看了多久 | 能看到你的观看记录 |

没声明就读不到：调用时 Promise 失败，错误里写明缺哪一项。宿主遇到不认识的值时不安装，提示需要更新 Aroha。

### 在追的作品

需要 `library`。

```js
const list = await aroha.library.following();   // [{ subject: 554779, title: "…" }]
```

`subject` 是 Bangumi 条目编号。同一条目只出现一次，按这个顺序排：

1. 「Bangumi 追番」模块开着并且已登录时，账号里的「在看」。
2. 最近 60 天在 Aroha 看过、还没看完、已对上 Bangumi 条目的剧集，最近看的排前面。电影和特典不算。

「看完」是指总集数已知，并且最后一集已经看过，中间漏看几集也算看完。总集数未知时一律算没看完，60 天没再看才会消失。总集数由「Bangumi 追番」模块提供，它关着、连不上 Bangumi，或 2 秒内没有答复，就是未知。

### 看过哪些集

需要 `history`。

```js
const seen = await aroha.library.watched([554779, 568244]);   // { "554779": [1, 2, 3], "568244": [] }
```

参数是 Bangumi 条目编号的数组，最多 200 个，写错时 Promise 失败。返回的集号是条目里的第几集，从 1 数，由小到大。在哪里看过都算：任何一台媒体服务器、用户自己添加的文件夹、下载好的文件，或 Bangumi 上标记过。后来手动改成没看过的不算。

### 观看统计

需要 `history`。

```js
const s = await aroha.history.summary({ from: "2026-12-01", to: "2026-12-31" });
```

`from` 和 `to` 写成 `YYYY-MM-DD`，是这台设备当前时区的日期，两天都算在内。省略哪个，那一头就不限。日期写错，或 `from` 晚于 `to` 时，Promise 失败。

| 字段 | 含义 |
|---|---|
| `minutes` | 总分钟数 |
| `episodes` | 看完了多少集 |
| `days` | 有几天看过 |
| `first` | 最早一条记录的日期，不受范围影响。没有记录时是 `null` |
| `byDay` | 每天的分钟数，如 `{ "2026-12-01": 48 }`。没看的日子不列出 |
| `byHour` | 24 个数，依次是 0 点到 23 点的分钟数 |
| `works` | 每部作品的 `work` `title` `minutes` `episodes`，按分钟从多到少，最多 200 部 |

- 分钟按实际花掉的时间算，暂停和缓冲不算。两倍速看完 40 分钟是 20 分钟。数字不取整，由脚本自己取。
- 集数只算范围内看完的，同一集看几遍都算一集，换一台服务器看也一样。电影和单个视频不计入集数。
- 播到 90% 后再正常播几秒，或播到片尾后跳过片尾，就算看完。直接拖过去不算。
- 动画一季是一部作品，其他剧整部是一部。
- `work` 是作品的编号，用来[取海报](#图片)。同一部作品的编号以后可能变，不要解析，也不要长期保存。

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

影片信息有 `title`、`subtitle` 和 `item`。`item` 含 `serverId` `id` `kind` `title` `providerIds`，剧集另有 `seriesTitle` `season` `episode`，还可能有 `year` `originalTitle` `runtime`。没有的字段会省略。不是从媒体库播放、而是直接打开视频时没有 `item`，改为 `file`，即本地路径或网址。

新一集开始时清掉上一集的状态。加载失败时可能没有 `started`。

## 播放控制

- 只读：`aroha.player.position` `duration` `paused` `speed` `playing` `title` `film`
- 操作：`aroha.player.seek(秒)` `play()` `pause()`。宿主把跳转限制在 0 到 10⁹ 秒之间。
- `film` 是一段文字，同一个来源的同一部影片总是一样，没有在播放时是 `null`。用来[存东西](#缓存)时区分影片，不要解析。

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

## 动作和口令

需要能力 `actions`。登记的动作会进入 Aroha 的动作表，「语音口令」、`aroha` 命令和 AI 助手都能直接调用，不用等 Aroha 更新。

```js
aroha.actions.add({
  name: "mark",
  summary: "记住现在播放到的位置",
  phrases: ["记住这里", "标记这里"],
}, () => {
  mark = aroha.player.position;
  aroha.toast("记住了");
  return { position: mark };
});
```

| 字段 | 说明 |
|---|---|
| `name` | 必填，匹配 `^[a-z][a-z0-9_-]{0,39}$`。完整名称是 `模块编号.name`，如 `aroha run example.bookmark.mark` |
| `summary` | 必填，一句话说明做什么，最多 200 字。AI 助手靠它选动作 |
| `phrases` | 用户会怎么说，最多 16 句，每句 2–20 个字。省略就不能用嘴说 |
| `parameters` | 最多 8 个：`name`，`type` 是 `bool` `number` `integer` `string`，可以加 `required` `help` `min` `max` `options` |
| `certainty` | `usual`（默认）听到就执行。`high` 要逐字说对，会离开当前影片或不好撤销的动作用它 |

- 只能在脚本启动时登记，每个模块最多 16 个。写错时安装会取消。
- 说法可以带参数：`{ text: "十分钟后提醒我", arguments: { seconds: 600 } }`。说法里的数字和参数的值相同时（时间按秒算），用户换成别的数字也能认出来。
- 说法和播放器自带的一样时，执行自带的。「跳过三十秒」这类近似说法也归播放器，登记前先对着「语音口令」说一遍。
- 函数得到参数对象，可以返回 Promise。返回值要能用 JSON 表示，会交给命令的调用者。抛出的错误给用户看，写成一句看得懂的话。30 秒内没有完成算失败。
- 口令执行后没有默认提示，需要时自己调用 `aroha.toast`。
- 脚本听不到用户说了什么，只在自己的动作被选中时得到通知。

### 调用播放器的动作

```js
await aroha.actions.run("seek", { position: 90 });
```

能调用 `play` `pause` `toggle` `seek` `skip` `speed` `volume` `mute` `subtitles` `track` `screenshot` `next` `previous` `close` `window` `danmaku` `upscaling` `interpolation`，参数用 `aroha actions` 查看。成功时没有返回值，没有在播放、参数不对或所属模块没开时 Promise 失败。

完整例子见[记住这里](../Examples/bookmark.arohaplugin)。

### 宿主必须做到

1. 动作名前面加上模块编号，模块不能占用播放器或别的模块的名字。
2. 只放行上面列出的动作。查找片库、读取观看记录和状态的动作不能调用，返回的内容也不交给脚本。
3. 停用或更新模块时移除它的动作，正在等结果的调用者得到失败。

## 页面

需要能力 `pages`。模块可以在侧边栏加自己的页面。脚本只描述内容，字体、颜色和大小由宿主决定。页面里没有 HTML 和输入框，要用户填的内容放在[设置](#设置)里。

```js
aroha.pages.add({ id: "week", title: "时间表", symbol: "calendar" }, async (page) => {
  const shows = await load();
  page.show(() => shows.map((show) => ({ type: "text", text: show.title })));
});
```

- 只能在脚本启动时加，每个模块最多 3 个，排在内置页面之后。
- `id` 在模块内唯一，匹配 `^[a-z][a-z0-9_-]{0,39}$`，更新时不要改。`title` 必填，最多 40 个字符。`symbol` 省略时用模块的图标。
- 不符合上面任何一条，这个页面就不会出现。脚本启动时就写错的，安装也会取消。
- 第二个参数是页面函数，可以返回 Promise。用户打开页面、按 ⌘R 或点「重试」时调用。从播放器或详情页回到这一页，也算重新打开。
- 页面函数的第二个参数是 `{ refresh }`。用户按 ⌘R 或点「重试」时是 `true`：这次不要用存着的旧数据，取不到就抛错，让用户看到。
- 声明了 `access` 的模块，应用里的记录变化时也会调用。只在页面正在显示时调用，最多每 2 秒一次。
- 声明了 `service` 的模块，`aroha.service.status()` 的内容变化时也会调用。只在页面正在显示时调用，最多每秒一次。

### page

模块启用期间，每个页面的 `page` 一直是同一个对象。

| 用法 | 作用 |
|---|---|
| `page.show(draw)` | 显示内容。`draw` 是函数，返回一个零件或数组。内容不随宽度变化时，也可以直接传零件 |
| `page.redraw()` | 用上次的 `draw` 重画 |
| `page.width` | 内容区的宽度，已去掉页边距，Mac 上按 20 向下取整。小屏 iPhone 上是 335 |
| `page.isOpen` | 页面是不是正在显示。被播放器或详情页盖住时是 `false` |
| `page.scrollTo(id)` | 滚到这个 `id` 的零件。刚显示或重画过，就等画好再滚 |

- 宽度变化时宿主会再次调用 `draw`。它只能用手上的数据计算，不能联网，也不能返回 Promise。
- 离开后内容会留着。再次打开时先显示上次的内容，同时调用页面函数。
- 内容不合格时 `page.show` 会抛错，画面和按钮保持原样。脚本自己接住这个错误，用户也会看到提示。

### 出错

页面函数、`draw` 或点击后的处理函数出错时：

- 还没有内容：显示错误和「重试」。
- 已有内容：内容不动，顶部显示错误和「重试」。

用户看到的是错误的 `message`，最多 300 字，请写成一句看得懂的话：`throw new Error("时间表暂时打不开，请稍后再试")`。

错误提示什么时候消失：

| 来源 | 消失时机 |
|---|---|
| 页面函数失败 | 它后来成功，或者 `page.show` 显示了合格的内容 |
| 点击后的处理函数失败 | 用户下一次点击，`page.show` 显示了合格的内容，或者页面函数后来成功 |
| 内容不合格，或 `draw` 抛错 | 下一次显示或重画成功，或者页面函数成功且那次没有不合格的内容 |

- `page.redraw()` 和宽度变化用的是旧数据，只能清掉第三种。
- 用户按 ⌘R 或点「重试」时全部清掉，再重新运行页面函数。
- 同时有几种时，显示表里靠上的那种。

### 零件

每个零件是一个对象：`{ type, … }`。`draw` 的返回值和 `children` 里可以再套数组，也可以混入 `null` 和 `false`，所以能写 `条件 && { type: "divider" }`。

| `type` | 样子 | 字段 |
|---|---|---|
| `column` | 从上往下排 | `children`。`gap` 间距，默认 8。`align`：`start`（默认）`center` `end`，设了 `width` 或 `grow` 时也决定内容靠哪边 |
| `row` | 从左往右排 | `children`。`gap` 间距，默认 8。`align`：`top` `center`（默认）`bottom` `baseline`（文字底边对齐） |
| `spacer` | 占满剩余空间，把两边推开 | 无 |
| `divider` | 一条细线 | 无 |
| `text` | 文字 | `text`。`style` `tone` 见下表。`bold` 加粗。`lines` 最多几行，1–50，多出的省略 |
| `duration` | 「31 小时 3 分」这样的大字 | `minutes`，四舍五入到分钟 |
| `poster` | 圆角海报，固定 2:3 | `image` 见[图片](#图片)。`width` 默认 138，范围 16–480。`badge` 左下角的小标签 |
| `button` | 按钮 | `title` `symbol` `onTap`。`style` 见下表。`disabled` 变淡，不能点。`busy` 正在处理，不能点 |
| `picker` | 一排选项，选一个 | `options: [{ value, label }]`。`selected` 当前的 `value`。`onChange(value)` |
| `select` | 左边是名称，右边是下拉菜单，适合选项多的时候 | `title`，`text` 名称下面的小字。`options` `selected` `onChange` 同 `picker`，选项可以带 `disabled: true`，列出来但不能选。`disabled` 整个变淡，不能点 |
| `switch` | 左边是名称，右边是开关 | `title`，`text` 名称下面的小字。`on` 是否打开。`onChange(on)` 得到 `true` 或 `false`。`disabled` 变淡，不能点 |
| `week` | 一排日期 | `days`，每天是 `{ weekday, day, dots, today, past, selected, onTap }` |
| `bars` | 柱状图，占满宽度，最高的一根突出显示 | `values`，`null` 表示还没到。`labels` 每根下面的字。`height` 默认 132，范围 40–320 |
| `clock` | 一圈 24 小时，0 点在上，看得多的时段突出显示 | `hours` 24 个数。`text` 中间的字。`caption` 它下面的小字 |
| `scale` | 一条线上标出几个数值各在哪里，最低和最高的写上名称，占满宽度 | `values`。`labels` 每个数值的名称，`hints` 鼠标停在那一点上时显示的字，都和 `values` 一样多。`min` `max` 两端代表的数，默认 0 和 1 |
| `progress` | 细进度条，占满宽度 | `value`，0–1。`track` 画出还没完成的部分 |
| `empty` | 没有内容时的提示，居中 | `symbol` `title` `text`。`children` 排在文字下面，如按钮 |

`text` 的样式：

| 字段 | 值 |
|---|---|
| `style` | `number` 特大数字，`title` 大号，`heading` 小标题，`body` 正文（默认），`label` 较小，`small` 最小，`tag` 带底色的小标签 |
| `tone` | `primary`（默认）`secondary` `tertiary`，依次变淡 |

`button` 的样式：

| `style` | 样子 |
|---|---|
| `pill` | 带边框的胶囊，默认 |
| `plain` | 只有图标和文字。`busy` 时图标换成转圈 |
| `more` | 小字，图标在文字后面。不写 `symbol` 就是向右的箭头 |

- `picker`、`select` 和 `switch` 选中哪个由脚本决定：在 `onChange` 里记下新值，再调用 `page.redraw()`。点已选中的那个不会触发。
- `week` 的 `weekday` 是文字，如 `"周一"`，`day` 是几号，这两项必填。`dots` 是日期下的圆点，最多 4 个。`today` 突出显示，`past` 变淡。没有 `onTap` 的日子不能点。
- 一次只看一天的页面，给那一天写 `selected: true`。这时突出的是它，不是 `today`，今天可以把 `weekday` 写成 `"今天"`。
- `lines`、`day` 和 `dots` 必须是整数。

任何零件都可以有：

| 字段 | 作用 |
|---|---|
| `id` | 给 `page.scrollTo` 用的名字，同一层里不能重复 |
| `width` | 固定宽度，8–1600 |
| `grow` | 占满这一行剩下的宽度 |
| `dim` | 变淡。海报的 `badge` 不变淡 |
| `label` | 朗读用的说明，可点的零件和文字在鼠标停留时也会显示。图表、图片、只有图标的按钮和整块可点的零件要写 |
| `pinned` | 只用在页面最前面的零件上：留在顶部，不跟着滚走。适合手机上的日期和切换，不要占太高 |
| `onTap` | 点击时调用，整块都能点 |

尺寸的单位是点，不是像素。超出范围的尺寸按最近的边界算。

### 图片

| `image` | 来源 |
|---|---|
| `"https://img.example.com/1.jpg"` | 网址，域名必须在 `hosts` 里 |
| `{ work: "…" }` | 媒体库里这部作品的海报。值取自 `aroha.history.summary()` 的 `work` |

- 网址图片最大 5 MB、5000 万像素，支持 JPEG、PNG、WebP、GIF（只显示第一帧）、HEIC、AVIF。
- 网址图片按网站给的缓存时间（`Cache-Control`）存在本机。
- 海报由宿主去取，脚本拿不到媒体服务器的地址。
- 取不到时显示灰底，脚本不会收到通知。用户按 ⌘R 或点「重试」时会再取一次。

### 上限

| 项目 | 上限 |
|---|---|
| 零件 | 3,000 个。`values` `labels` `hints` `hours` `days` `options` 里的每一项也算一个 |
| 嵌套 | 20 层 |
| 整页 | 1 MiB，按转成 JSON 后的大小算 |
| 每段文字 | 500 字，并且不超过 2,000 个 Unicode 码位（防止一个字上叠加大量符号） |
| 数字 | 绝对值不超过 10⁹ |

超过任何一项，或者字段的类型写错，这次的内容整页作废，按[出错](#出错)处理。类型写错时，错误里写明位置，如 `[0].children[2].gap`。

不认识的 `type` 只跳过那一个零件，连同它的 `children`，并记入日志。`style`、`tone` 和 `align` 的值不认识时按默认值处理。

### 打开作品

```js
aroha.open({ subject: 554779, url: "https://bgm.tv/subject/554779" });
```

媒体库里有这部作品就打开它的详情页，没有或 4 秒内没找到，就用浏览器打开 `url`。

- `subject` 是 Bangumi 条目编号，`url` 必须是 https，域名在 `hosts` 里，不能带账号密码。
- 可以只写一个。只写 `subject` 时，库里没有就什么也不发生。只写 `url` 时直接打开网页。
- 「Bangumi 追番」模块开着时，没有关联过的作品也会按标题和季去媒体库里找。应用刚启动、媒体库索引还没建好时，第一次点可能会打开网页。

### 分享图

```js
aroha.share({
  title: "2026 年 12 月",
  minutes: 1863,
  image: { work: works[0].work },
  lead: { title: "学生会也有洞！", minutes: 432 },
  facts: [{ value: "11", label: "部作品" }],
  bars: { values: [48, 0, null], labels: ["1", "2", "3"] },
  items: [{ image: { work: works[1].work }, title: "…", minutes: 120 }],
});
```

宿主画一张 1080×1620 的图片，先给用户预览，再由用户拷贝、保存或分享。底部的图标、「Aroha 播放器」和二维码由宿主加，模块改不了。

| 字段 | 说明 |
|---|---|
| `title` `minutes` | 必填。时间段的名称和总时长 |
| `image` | 背景大图，写法同[图片](#图片) |
| `lead` | 看得最多的一部：`title` `minutes` |
| `facts` | 最多 4 个：`value` `label`，都是文字 |
| `bars` | 柱状图：`values` 和 `labels`，各最多 62 个 |
| `items` | 最多 6 个：`title` `minutes`，`image` 可省略 |

除了 `title` 和 `minutes`，其他都可以不写，写了就要填全。每段文字最多 100 字、400 个码位，换行会变成空格。数字绝对值不超过 10⁹，全部内容最多 64 KB。不符合时不会出现预览，只记日志。取不到图片时，在原处写上片名。

### 只能由点击触发

`aroha.open`、`aroha.share` 和 `aroha.service` 的[五个操作](#操作)只在用户点了本模块页面后的 1 秒内有效：

- 从点下去的那一刻算起，中间 `await` 花掉的时间也算。需要的数据请提前准备好。
- 点一次只能用一次。
- 用户离开这一页，或者它被播放器、详情页盖住，这次点击就作废。还在查找的作品不再打开，分享预览也会关掉。
- 都没有返回值。没生效时只记日志，脚本不会知道。

### 完整例子

`manifest.json`：

```json
{
  "id": "mira.recent",
  "name": "最近看了什么",
  "summary": "列出最近 7 天看过的作品",
  "symbol": "clock",
  "tint": "#5B8DEF",
  "version": "1.0.0",
  "apiVersion": 1,
  "kind": "script",
  "enabledByDefault": true,
  "category": "追番",
  "requires": ["pages"],
  "access": ["history"],
  "config": []
}
```

`main.js`：

```js
let all = false;

function daysAgo(n) {
  const d = new Date();
  d.setDate(d.getDate() - n);
  return [d.getFullYear(), d.getMonth() + 1, d.getDate()].map((x) => String(x).padStart(2, "0")).join("-");
}

const line = (w) => ({
  type: "row", gap: 14, children: [
    { type: "poster", image: { work: w.work }, width: 44 },
    { type: "text", text: w.title, lines: 1, grow: true },
    { type: "text", text: `${Math.round(w.minutes)} 分钟`, style: "label", tone: "secondary" },
  ],
});

aroha.pages.add({ id: "recent", title: "最近", symbol: "clock" }, async (page) => {
  const { minutes, works } = await aroha.history.summary({ from: daysAgo(6) });
  page.show(() => {
    if (!works.length) return { type: "empty", symbol: "clock", title: "最近 7 天没有观看记录" };
    return [
      { type: "duration", minutes },
      (all ? works : works.slice(0, 5)).map(line),
      works.length > 5 && {
        type: "button", title: all ? "收起" : "显示全部",
        onTap: () => { all = !all; page.redraw(); },
      },
    ];
  });
});
```

更完整的例子见[番剧时间表](../modules/schedule.arohaplugin)和[观看统计](../modules/stats.arohaplugin)。

### 宿主必须做到

1. 脚本里的函数不离开脚本引擎。交给界面的是 JSON，每个函数换成一个编号。点击时把画面的版本号、编号和 `picker` 的值送回脚本一侧，由那里调用函数。
2. 每接受一次新内容，版本号加一。点击带着它所在画面的版本号，与当前不符就丢弃。
3. 先检查，再替换。内容不合格时，画面、版本号、处理函数和用来重画的 `draw` 都保持原样，旧按钮继续可用。
4. 先去掉不认识的 `type`，不看它的其他字段，再检查剩下的。不认识的字段忽略。已知字段的类型写错或缺少必填字段时，整页不接受，错误写明位置。
5. `page.width` 只由窗口留给页面的空间决定，内容再宽也不能影响它，否则会来回重画。
6. 取整后的宽度变了才重画。连续拖动时至少隔 50 毫秒，并且不短于上次重画用时的两倍，最后一次一定用最终的宽度。隐藏期间宽度变了，下次打开时先重画。
7. 页面函数可能还没结束又被调用。成功或失败只看最近一次调用，较早那次的结果忽略。
8. 点击时刻由宿主用单调时钟记录，只记当前画面上的有效点击。[只能由点击触发](#只能由点击触发)的调用到达宿主时再核对是否在 1 秒内，用过就作废，离开或盖住页面时也作废。
9. `access` 每次调用都核对。没声明就让 Promise 失败，不返回任何数据。
10. 不告诉脚本这些事：`aroha.open` 和 `aroha.share` 的结果，图片有没有取到，海报的地址。`works` 里的 `work` 也不能含有服务器的编号或地址。
11. 网址图片遵守[联网](#联网)一节的全部要求。先看类型和像素数再解码，不在主线程解码，内存占用要有上限。
12. 分享图底部的图标、名称和二维码由宿主画，不接受脚本的内容。
13. 停用、更新或卸载时立即移除页面，正停在这一页就回首页，并清掉内容、处理函数、等待中的任务和图片。脚本手里剩下的 `page` 和 `aroha` 再怎么调用都不起作用。
14. 更新正在显示的模块后，要调用新版本的页面函数，不能留着旧画面。

## 首页、详情页和播放器里的位置

这三种位置复用[页面](#页面)的零件、上限和出错处理，只能在脚本启动时登记。`id` 只要在同一种位置里不重复。`aroha.open` 在这里也能用，`aroha.share` 只在侧边栏的页面里有效。

| 位置 | 能力 | 每个模块最多 | 标题 |
|---|---|---|---|
| 首页栏目 | `home` | 2 | 最多 20 字 |
| 详情页内容 | `detail` | 2 | 最多 20 字 |
| 播放器按钮 | `player.buttons` | 3 | 最多 6 字 |

### 首页栏目

```js
aroha.home.add({ id: "recent", title: "看得最多" }, async (page) => {
  const { works } = await aroha.history.summary();
  page.show(works.map((work) => ({ type: "poster", image: { work: work.work }, label: work.title })));
});
```

- 每个零件是一张卡片，从左往右排，放不下就横向滚动。写 `layout: "block"` 时改为从上往下排，占满宽度。
- 没有内容时调用 `page.show([])`，整栏不显示。用户可以在「编辑首页」里关掉它。
- 滚走再滚回来，10 分钟内不会重新调用。声明了 `access` 的模块每次都会调用。
- 没有登录媒体服务器、也没有片源库时，首页不显示栏目。

### 详情页内容

```js
aroha.detail.add({ id: "links", title: "相关链接" }, (page, { work }) => {
  if (!work.subject) return page.show([]);
  page.show({ type: "button", title: work.title, onTap: () => aroha.open({ subject: work.subject }) });
});
```

- 电影、剧集、季和单集的详情页都会调用。用 `work.kind` 判断，用不上就 `page.show([])`。
- `work` 有 `kind`（`movie` `series` `season` `episode`）`title` `providerIds` `genres`，还可能有 `originalTitle` `seriesTitle` `year` `season` `episode` `seasonProviderIds`，以及 Bangumi 条目编号 `subject`。剧集页的 `season` 是用户选中的那一季。不含服务器的地址和编号。
- 换了作品或换了一季就重新调用，并给一个新的 `page`。旧的 `page` 再调用什么都不起作用，所以上一部作品的请求晚到也不会显示错。

### 播放器按钮

```js
aroha.buttons.add({ id: "end", title: "几点看完", symbol: "clock" }, () => aroha.toast("23:40 看完"));
aroha.buttons.add({ id: "note", title: "笔记", symbol: "pencil", panel: true }, (page) => page.show(draw));
aroha.buttons.light("note", true);   // 点亮，传 false 恢复
```

- 按钮先放在「模块」面板里，用户可以拖到控制栏。
- 写了 `panel: true`，点击时弹出一个小面板，函数得到 `page`，`page.width` 固定是 276。没写就直接执行函数，出错时提示用户。

## 皮肤

需要能力 `skins`。用户在「设置 → 外观」里选择，每个模块最多 8 套，只能在脚本启动时登记。

```js
aroha.skins.add({
  id: "mint", name: "薄荷",
  light: { background: "#F4FAF7", surface: "#FFFFFF", text: "#12231C", accent: "#1F7A5A" },
  dark: { background: "#0D1512", surface: "#17221D", text: "#EDF7F2", accent: "#7FDDB8" },
});
```

| 字段 | 说明 |
|---|---|
| `id` `name` | 必填。`id` 更新时不要改，否则用户的选择会失效。`name` 最多 12 字 |
| `light` `dark` | 必填，浅色和深色各一份。都要有 `background` 页面底色、`surface` 卡片、`text` 文字、`accent` 强调色 |
| 其他颜色 | 可省略，由宿主推算：`sidebar` `surfaceLow` `surfaceHover` `surfaceHigh` `surfaceHighest` `secondaryText` `tertiaryText` `onText`（`text` 色块上的字）`onAccent`（强调色块上的字） |
| `panel` | 播放器面板的颜色，要够深，上面总是浅色的字 |
| `roundness` | 圆角的倍数，0–2，默认 1 |
| `image` | 页面后面的插图，https 地址，域名要在 `hosts` 里，格式同[图片](#图片)。选中这套皮肤时才下载 |
| `imageOpacity` | 插图的不透明度，0.05–0.4，默认 0.2 |

- 颜色写成 `#RRGGBB`。
- 字和底色太接近时不接受，错误里写明是哪个颜色、差多少。
- 字号、间距和动画不能改，错误提示的红色也不变。
- 插图不显示在详情页、设置和弹窗里。取不到时只用底色。
- 停用模块后换回默认皮肤，重新打开时恢复用户的选择。

## 下载番剧的程序

需要能力 `service`，只给从「发现」安装的官方模块 `aroha.anirss` 用。联调时怎样打开，见[模块说明](MODULES.md#service)。

```json
"requires": ["pages", "service"],
"service": "ani-rss"
```

`service` 目前只能写 `ani-rss`，一个按订阅自动下载番剧的程序。安装、启动、停止和看护都由宿主做，模块启用时运行，停用或退出 Aroha 就停。没声明或不许用时，`status()` 会抛错，`call()` 和 `files()` 的 Promise 失败，其他调用没有作用。

### 状态

```js
const { state, own, done, total, message, notice } = aroha.service.status();
```

直接返回，不是 Promise，可以在 `draw` 里用。

| 字段 | 含义 |
|---|---|
| `state` | `none` 没装，`installing` 正在下载，`starting` 正在启动，`running` 可用，`failed` 出错 |
| `own` | `true` 是 Aroha 装的，`false` 是用户自己的 ani-rss |
| `done` `total` | 已下载和一共多少 MB |
| `message` | 出错的原因，没有就是 `null` |
| `notice` | 要提醒用户的一句话，没有就是 `null` |

### 调用接口

```js
const { weekList } = await aroha.service.call("listAni");
await aroha.service.call("deleteAni", { body: [id], timeout: 20 });
```

- 能调用：`listAni` `torrentsInfos` `rssSource/list` `rssSource/groups` `rssToAni` `previewAni` `addAni` `setAni` `deleteAni` `batchEnable` `refreshAni` `refreshAll` `rssStatus`。
- 成功时得到 ani-rss 返回的 `data`，没有就是 `null`。失败时 Promise 失败，错误是它给的 `message`，最多 300 字。
- `query` 和 `body` 可省略。`body` 按 JSON 发送，最大 1 MB。`timeout` 是秒，1–180，默认 30。
- 下载好的番剧文件不会被删除、移动或替换，`deleteFiles`、`move` 和 `override` 写什么都按 `false` 发送。也不能改保存位置。
- `own` 为 `true` 时，`deleteAni` 成功后，宿主会停掉这部番还没下完的下载，并清掉没下完的部分。
- `own` 为 `true` 时，`body` 里要由 ani-rss 去下载的地址，域名必须写在 `hosts` 里：`url`、`image`、`standbyRssList` 每一项的 `url`，以及 `rssSource/groups` 的 `id`。只有 `source` 是 `anibt` 或 `ag` 时，`id` 可以写 Bangumi 条目编号。

### 下载好的文件

```js
const files = await aroha.service.files();   // [{ path: "番名/Season 1/[字幕组] 番名 S01E05.mkv", size: 471000000, date: 1798115961969 }]
```

`path` 从下载文件夹算起，`size` 是字节，`date` 是下载完成的时间，用毫秒表示。还没下完的不列。`own` 为 `false` 时文件在别处，返回空数组。

### 操作

[只能由点击触发](#只能由点击触发)。

| 用法 | 作用 |
|---|---|
| `aroha.service.install()` | 下载并安装，中断过就接着下 |
| `aroha.service.connect()` | 连接用户自己的 ani-rss。先在本机找，找不到就弹出窗口让用户填。已经由 Aroha 装好时没有作用 |
| `aroha.service.restart()` | 出错后再试一次：接着安装、重新启动，或者让用户重填密钥 |
| `aroha.service.openFolder()` | 打开下载文件夹 |
| `aroha.service.play({ path, subject, title, season, episode })` | 播放一个下载好的文件 |

`play` 的五项都要写。`path` 取自 `files()`，`subject` 是 Bangumi 条目编号，`episode` 是条目里的第几集，从 1 数。写错集号会记错用户的观看进度，文件名里有 `S01E05` 这样的标记时，宿主会核对，对不上就不播放。播放后弹幕、续播、看过标记和统计都和媒体库里一样。不能播放时，由宿主告诉用户原因。

### 宿主必须做到

1. 不把程序的地址、密钥和密码交给脚本，错误里也不能有，也不写进日志。
2. 接口名、参数和内容在宿主一侧核对，不在名单里的不发出。
3. 只播放下载文件夹里已经下完的视频。拒绝 `..`、绝对路径和指向外面的符号链接，开始播放时再核对一次。
4. 模块停用后，还没回来的结果直接丢弃。更新模块不重启程序。
5. 程序和模块一起卸载，用户的订阅和番剧留下。
6. 能不能用只看安装时宿主自己记下的来源。文件夹里写的编号和来源都不算数，不许用的模块被停用或卸载时，也不能动到程序。

## AI 服务

需要能力 `ai`，只给从「发现」安装的官方模块用，因为调用可能花用户的钱。用哪个服务由用户在「设置 → AI 服务」里选一次，所有模块共用，脚本拿不到地址、密钥和模型。识别语音可以选本机，这时声音不离开用户的设备。

```json
"requires": ["ai"],
"ai": ["chat", "transcribe"]
```

| `ai` | 能做什么 |
|---|---|
| `chat` | 向对话模型提问，用来翻译 |
| `transcribe` | 识别正在播放的影片里说了什么 |

只写用到的。没声明或不许用时，`status()` 会抛错，其他调用的 Promise 失败。

### 填好了没有

```js
const { chat, translate, transcribe, local, download } = aroha.ai.status();   // chat 和 transcribe 填好了是 true
```

直接返回，不是 Promise。只说明填没填好，不保证能连上。用户选了系统翻译时 `translate` 是 `true`，`chat` 是 `false`；2.3.0 没有 `translate`。本机识别不用填，`transcribe` 一直是 `true`。`local` 说明语音在哪里识别：用在线服务时是 `false`，在本机时是已经下载好模型的语言，如 `["ja"]`，一个都没下载就是 `[]`；2.4.0 和更早的版本没有 `local`。`download` 只在下载本机识别模型时有，0–1。

### 对话

```js
const { text, finish } = await aroha.ai.chat({
  messages: [{ role: "system", content: "…" }, { role: "user", content: "…" }],
  json: true,
});
```

| 字段 | 说明 |
|---|---|
| `messages` | 必填，1–100 条。`role` 是 `system` `user` `assistant` |
| `json` | 要求只回答一个 JSON 对象。宿主会打开模型的 JSON 模式，消息里没提到 JSON 时再补一句要求。模型不支持这个模式时，宿主去掉它重问一次。所以不保证回答一定是合格的 JSON，解析时要接住错误 |
| `temperature` | 0–2。省略就不发送 |
| `timeout` | 秒，5–600，默认 120 |

`finish` 是 `stop`，回答被截断时是 `length`，也可能是服务给的其他值。全部内容最多 1 MB。服务不肯处理某段内容时，错误里有「没有接受这段内容」。

### 系统翻译

```js
const { texts, from } = await aroha.ai.translate({ texts: ["こんにちは"], to: "zh-Hans" });
```

用 macOS 自带的翻译，只在 `status().translate` 是 `true` 时能用，`ai` 里写 `chat` 就可以。

| 字段 | 说明 |
|---|---|
| `texts` | 必填，1–500 段文字。一段对一段，不看上下文 |
| `to` | 必填，语言代码，如 `zh-Hans` `ja` |
| `sample` | 同一份内容的更多文字，用来认原文是什么语言。省略时只看 `texts` |

返回的 `texts` 顺序不变，`from` 是认出的原文语言。它和 `to` 相同时原样返回。没有语言包时系统会问用户要不要下载，用户不下载就失败。

### 识别语音

```js
let from = 0;
for (;;) {
  const r = await aroha.ai.transcribe({ from, length: 300, language: "ja" });
  use(r.segments);
  if (r.done) break;
  from = r.to;
}
```

| 参数 | 说明 |
|---|---|
| `from` | 必填，从影片的第几秒开始 |
| `length` | 最多识别多少秒，10–600，默认 300 |
| `language` | 语言代码，如 `ja`。省略时由模型判断 |
| `prompt` | 上文，帮模型接上语气和人名，只用最后 600 字 |

| 返回 | 含义 |
|---|---|
| `from` `to` | 这次实际识别的范围。`to` 落在声音最小的地方，下一次从这里开始 |
| `done` | 声音到头了 |
| `silent` | 这一段没有声音，没有上传 |
| `track` | 用的是哪条音轨。没有名字和语言时是 `""`，有同名的就带上序号，如 `日语 · #2` |
| `segments` | 每句的 `start` `end` `text`，时间是影片里的秒数。`quiet` 表示这句落在几乎没有声音的地方，`noSpeech` 是模型认为没人说话的可能性，0–1，没给就是 `null`。`quiet` 是 `true`、`noSpeech` 又高的，多半是模型编出来的 |

只对正在播放的影片有效。音轨由宿主选：先找标明台词或人声的，再用正在听的，再用默认的。有别的音轨时不用评论音轨。每次请求都重新选，用户换了音轨，`track` 就会变。

时间来自识别服务。宿主会同时要求逐词时间，这样每句的起点才准，中间停顿很久的两句也会分开。不支持逐词时间的服务也能用，但有的句子会偏几秒，宿主不修正。本机识别不用 `prompt`，也不给 `noSpeech`。

### 取消

`aroha.ai.cancel()` 取消本模块所有进行中的请求，它们的 Promise 失败，错误是 `已取消`。换片时宿主也会这样取消。

### 宿主必须做到

1. 不把地址、密钥和模型名交给脚本，错误里也不能有。密钥不写进日志、普通设置和设置导出。
2. 能不能用只看安装时宿主自己记下的来源，和 [`service`](#下载番剧的程序) 一样。
3. 不带着密钥跳转到别的主机。
4. 错误是一句给用户看的话。遇到 429 和 5xx 时再试两次，额度用完就不再试。
5. 识别用的声音由宿主另开一个连接读取，用到哪读到哪，不提前下载整部影片。播放器缓冲不够时先让播放器读。媒体服务器不能因此多记一次播放。
6. 时间要和播放器显示的一致，算上影片和音轨各自的起始时间。
7. 每次上传不超过 25 MB。模型不返回时间时，直接说明要换哪一类模型。

## 正在播放的字幕

需要能力 `subtitles`。读取影片的字幕，加上自己生成的字幕，并在播放器的字幕面板里加一栏。

### 面板

```js
aroha.subtitles.panel({ title: "翻译" }, async (page) => {
  page.show(() => [{ type: "button", title: "开始", onTap: start }]);
});
```

- 只能在脚本启动时加，每个模块一栏，`title` 最多 4 个字。面板里最多显示 3 个模块的栏。
- `page` 和[页面](#page)的用法一样，零件、上限和出错时的处理也一样。`page.width` 固定是 276。
- 用户切到这一栏时调用页面函数，面板里没有 ⌘R。

### 读取

```js
const tracks = aroha.subtitles.list();
const { cues, language, title } = await aroha.subtitles.read(tracks[0].id);   // cues: [{ start, end, text }]
```

| `list()` 的字段 | 含义 |
|---|---|
| `id` | 编号，是文字，换片后失效 |
| `title` `language` `codec` | 名称、语言和格式，没有就是 `null` |
| `text` | `false` 是图片字幕，如 PGS 和 VobSub，读不出文字 |
| `external` | 是不是外挂字幕 |
| `selected` `secondary` | 是不是当前的主字幕、第二字幕 |
| `own` | 本模块加的，就是当时的 `id`，否则是 `null` |

- `read` 得到整条字幕。时间是影片里的秒数，精确到毫秒，按先后排好。文字去掉了样式、绘图和逐字特效，多行用 `\n` 分开，同一句话叠了几层时只留一句。
- 影片里自带的字幕可能要等几分钟：宿主要读完整部影片才找得齐。媒体服务器能单独给出时会快很多。
- 图片字幕、读不到和换片时 Promise 失败，错误是一句给用户看的话。

### 添加

```js
aroha.subtitles.add({
  id: "zh", title: "中文 · AI", language: "zh", select: "primary",
  cues: [{ start: 12.5, end: 14.2, text: "早上好", note: "おはよう" }],
});
aroha.subtitles.remove("zh");
```

- 加好后和别的字幕一样，可以选作主字幕或第二字幕，样式跟随用户的设置。换片或停用模块后消失。
- `note` 可省略，是 `text` 上面一行较小的字，双语字幕用它放原文。
- `select` 是 `"primary"` 或 `"secondary"`：把这条字幕放到主字幕或第二字幕，之后替换时带上它也一样，用户关掉了也会重新打开。省略就不动用户的选择。所以只在用户点了按钮后的第一次带上它，后面陆续更新时省略。
- 用同一个 `id` 再加一次就是替换：不带 `select` 时，选在哪里、开着还是关着都不变，所以可以边生成边更新。每条每秒最多换一次，中间的跳过，最后一次一定生效。
- 影片还在加载时也可以加，开始播放后出现。
- 每个模块最多 8 条，每条最多 20,000 行、8 MB，每行最多 2,000 字。写错时抛错。

`aroha.subtitles.onChange(fn)`：字幕的列表或选择变了，或者换了影片时调用，没有参数。

### 宿主必须做到

1. 没有模块加栏时，字幕面板和原来一样。停用模块时，如果正停在它那一栏，回到字幕列表。
2. 替换时先加好新的再去掉旧的，画面上的字幕不能闪。用户为这部作品记住的字幕选择不受影响。
3. 字幕里的 `{`、`\` 和 `<` 原样显示，不能当成样式或命令。
4. 读取用自己的连接，不影响播放。时间要和播放器显示的一致，算上影片的起始时间。影片的请求头只发给影片所在的服务器。
5. 换片时取消读取，等着替换的字幕也作废。临时文件用完就删。

## 弹幕

需要能力 `danmaku`。替换正在显示的弹幕文字，如翻译。

```js
const list = aroha.danmaku.texts();   // [{ text: "草", count: 12 }]
aroha.danmaku.replace({ "草": "哈哈" });
aroha.danmaku.replace(null);          // 恢复原文
aroha.danmaku.onChange(() => { });    // 载入了另一批弹幕，或者用户打开、关掉了弹幕
```

- `texts()` 是载入时的原文，去掉重复，按第一次出现的先后排，`count` 是出现的次数。没有弹幕，或者用户关掉了弹幕时，是空数组。
- `replace` 每次都是完整的一份：没写到的显示原文。已经在画面上的不变，之后出现的用新文字。
- 换一集或重新载入后回到原文，停用模块后也是。
- 用户开着繁转简时，替换后的文字也会转换。

## 缓存

需要能力 `cache`。存重新生成很费时间的内容，重启和更新后还在，卸载模块时删除。

```js
await aroha.cache.set("week", { list });
const week = await aroha.cache.get("week");   // 没有就是 undefined
await aroha.cache.remove("week");
```

- 名字最多 200 个字。值要能用 JSON 表示，每项最多 4 MB。
- 每个模块最多 64 MB，超过时先删最久没用的。系统清理缓存时也可能删掉，所以取不到时要能重新生成。
- 每个模块只能读写自己的。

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

脚本抛出的错误只进日志，不影响播放。页面里的错误[另有说明](#出错)。启动时出错则安装或更新取消，保留原来的版本。停用后，宿主移除模块的页面、首页栏目、详情页内容、播放器按钮、皮肤、动作、字幕面板里的栏、菜单、浮层、生成的字幕、替换的弹幕文字、字幕和片段提供方、滤镜、定时器和临时文件。

## macOS 版

- 用 JavaScriptCore 运行，脚本在主线程执行，长循环会卡住界面。
- 滤镜在「画面 → 滤镜」里选择，需要先启用「Aroha 超分与补帧」。
- 用户填的地址是 IP、`localhost` 或 `.local` 名字时，可以用 HTTP。普通域名必须用 HTTPS，否则系统会拒绝（错误 -1022）。
- 运行 `swift run --package-path Examples/script-check` 检查脚本运行时、访问限制、页面、字幕和 `aroha.service`，不需要联网。
