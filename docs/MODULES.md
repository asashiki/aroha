# 发布 Aroha 模块

任何人都能发布模块，不用申请。

| | 非官方 | 官方 |
|---|---|---|
| 怎么上架 | 给自己的 GitHub 仓库加标签 `aroha-module` | 向主仓库提 Pull Request |
| 谁来检查 | 程序只检查格式，没有人审核 | 维护者审核每次改动 |
| 在应用里 | 「模块 → 发现」的「非官方」区，第一次安装前要确认 | 「发现」最上面，点一下就装 |
| 代码放哪 | 你的仓库 | 主仓库的 `modules/` |

Aroha 2.0.8 和更早的版本看不到「非官方」区。

## 发布到非官方区

### 1. 写模块

一个仓库放一个模块，两个文件都放在仓库根目录：

```text
manifest.json    名称、版本、要访问的网站、要读取的记录、设置项
main.js          脚本，UTF-8，最大 1 MiB
```

可以从[最小示例](../Examples/hello.arohaplugin)开始，记得把 `id` 换成自己的。脚本能做什么，看[脚本接口](SCRIPT_API.md)。依赖要打包进 `main.js`，不能用 Node 或浏览器的接口。

试运行：把两个文件放进名为 `随便起.arohaplugin` 的文件夹，拖到 Aroha 的「模块」页。测试完先卸载，再从「发现」安装正式版，两者不会互相覆盖。

有[页面](SCRIPT_API.md#页面)的模块启用后会出现在侧边栏。停在那一页按 ⌘R 会重新读取数据。改了代码要再拖一次。

拖进来的文件夹不会询问 `hosts` 和 `access`，拖别人的模块之前，先看一遍它的 `manifest.json`。

### 2. 本地检查

```bash
git clone https://github.com/asashiki/aroha.git
node aroha/Tools/build-catalog.mjs --module 你的模块文件夹
```

需要 Node 20 或更新版本。这里用的规则和收录时一样，有问题会逐条列出来。

### 3. 加许可证，推送

在仓库根目录放许可证文件，例如 MIT 的 `LICENSE`。仓库首页右侧能看到许可证名称，才算被 GitHub 识别。没有许可证的仓库不会收录，因为 aroha.win 要转发你的代码。

### 4. 加标签

在仓库首页「About」旁的齿轮里，给 Topics 加上 `aroha-module`。

程序每隔几小时收录一次，GitHub 的搜索也可能晚一点才更新。

### 没有出现？

登录 GitHub，打开 [Modules 工作流](https://github.com/asashiki/aroha/actions/workflows/modules.yml)最近一次运行，Summary 里有找到的仓库和跳过的原因。

列表里没有你的仓库，说明搜索没找到它：标签没加对，搜索还没更新，或者仓库是 fork、已归档。这两种仓库不收录。

每个账号最多收录 10 个模块。目录最多 300 个，列表和文件的总大小也有上限。满了以后已收录的模块不受影响，新模块和变大的更新要等有空位。

## 更新

推送新代码，并**调大 `version`**。版本号没变大时，线上保持原来的内容。发布过的版本号不能换成别的内容，也不能退回更小的版本。

- 收录的是默认分支的最新提交，不看 Release。
- 应用在后台自动更新装好的模块，官方和非官方都一样，没有「更新」按钮。原来的设置和开关都会保留。
- 只有第一次安装非官方模块时要用户确认。更新里新增的网站、读取的记录或要运行的程序，不再询问。
- 官方模块的每次更新仍由维护者审核；非官方模块的更新没有人审核，装过的用户会直接用上。
- 更新失败时，继续运行原来的版本。
- `minAppVersion` 高于用户的 Aroha 版本时，模块停在已安装的版本。
- 应用里不显示模块的版本号，但发布更新仍要调大 `version`。
- Aroha 2.2.0 和更早的版本不会自动更新，用户要在「发现」里点「更新」，新增的部分仍要确认。
- 新版本没通过检查，或者 GitHub 暂时出错时，线上保留上一版。

## ID 归谁

- 不能用 `aroha.` 或 `example.` 开头，也不能和官方模块重名。
- 谁先被收录就归谁，一直有效。仓库删除以后，别人也拿不到这个 ID。
- 两个新仓库同时用同一个 ID 时，归创建时间更早的仓库。
- 仓库改名或转移不影响。换到另一个新建的仓库就算另一个作者，要用新 ID。
- 一个仓库最多登记 5 个 ID。换 ID 等于发布新模块，老用户收不到更新。

## 不想发布了

去掉标签，或者把仓库归档，下次收录时就会从列表移除。删掉许可证或仓库也一样。已经安装的用户可以继续用。

## 下架

有问题的模块会进入[下架名单](../modules/takedowns.json)，官方和非官方都一样。它会从「发现」消失，已经安装的会自动停用，并显示原因。

如果名单写了修复版本，发布达到该版本的更新后会重新收录，用户装上这个版本后就能继续用。对下架有疑问，可以[提 issue](https://github.com/asashiki/aroha/issues)。

## manifest.json

```json
{
  "id": "mira.subs",
  "name": "字幕助手",
  "summary": "按集查找字幕",
  "symbol": "captions.bubble",
  "tint": "#5B8DEF",
  "version": "1.0.0",
  "apiVersion": 1,
  "kind": "script",
  "enabledByDefault": true,
  "category": "工具",
  "requires": ["settings", "fetch", "tracks"],
  "hosts": ["api.example.com", "config:server"],
  "config": [
    { "key": "server", "title": "服务器地址", "type": "text" }
  ]
}
```

文件最大 16 KiB。表里没有的字段不会发布。

| 字段 | 必填 | 说明 |
|---|---|---|
| `id` | 是 | 稳定的编号，如 `mira.subs`。小写字母开头，至少两段，最多 96 个字符 |
| `name` | 是 | 名称，最多 80 个字符 |
| `summary` | 是 | 一句话说明，最多 1000 个字符，卡片上显示两行 |
| `symbol` | 是 | 图标，填 [SF Symbols](https://developer.apple.com/sf-symbols/) 的名称 |
| `tint` | 是 | 颜色，`#RRGGBB` |
| `version` | 是 | 点分数字，如 `1.2.0`，最多 4 段 |
| `apiVersion` | 是 | 接口版本，目前是 `1` |
| `kind` | 是 | 固定为 `"script"` |
| `enabledByDefault` | 是 | 安装本地文件夹后是否直接启用。从「发现」安装总是启用 |
| `category` | 是 | 分类，最多 32 个字符，如 `画质` `弹幕` `追番` `工具` |
| `config` | 是 | 设置项，见下文。没有就写 `[]` |
| `requires` | 否 | 缺了就不能运行的[能力](SCRIPT_API.md#版本与能力)。应用不支持时不让安装 |
| `hosts` | 否 | 要访问的网站，见下文。不写就不能联网 |
| `access` | 否 | 要读取的记录，见下文。不写就读不到 |
| `service` | 否 | 要用到的程序，见下文。只给官方模块 `aroha.anirss` 用 |
| `ai` | 否 | 要用的 AI 服务，见下文。只给官方模块用 |
| `platforms` | 否 | 只支持部分平台时才写：`macos` `ios` `android` `windows` `linux`。iPhone 和 iPad 都算 `ios`；用到 `service` 或 `video.filters` 的模块只在 macOS 上提供，不用写 |
| `minAppVersion` | 否 | 需要的最低 Aroha 版本，如 `2.1.0` |
| `author` | 否 | 作者名，最多 100 个字符。非官方区显示仓库所有者 |
| `homepageURL` | 否 | https 主页。非官方区固定为仓库地址 |

### hosts

最多 16 项，安装前会显示给用户。没列出的网站一律连不上，重定向过去也不行。

| 写法 | 能访问 |
|---|---|
| `api.example.com` | 这个域名，仅限 HTTPS 和 443 端口 |
| `api.example.com:8443` | 同上，换成指定端口 |
| `config:server` | 用户在 `server` 这一设置项里填的地址，可以是局域网，也可以用 HTTP |

- 域名用小写。子域名要逐个写，不支持通配符和 IP。中文域名写成 `xn--` 形式。
- 上面的公网域名不能指向本机或局域网。要连用户自己的服务器，只能用 `config:`。
- `config:` 后面的设置项必须是 `text` 类型，不能带 `defaultValue`。地址由用户填写，脚本改不了。

### access

安装前会显示给用户。没列出的，脚本一律读不到。

| 值 | 能读到 | 用户看到的说明 |
|---|---|---|
| `library` | 在追哪些作品 | 能看到你在追的作品 |
| `history` | 看过什么、什么时候看的、看了多久 | 能看到你的观看记录 |

- 只写真正用到的，不能重复。读取方法见[脚本接口](SCRIPT_API.md#读取记录)。
- 同时写了 `hosts` 时，用户还会看到「能把这些内容发到上面的网站」。

### 页面

要在侧边栏显示页面，在 `requires` 里写 `"pages"`。不支持的 Aroha 装不了这个模块：2.0.4 到 2.0.8 显示「版本不兼容」，以后的版本缺少某项能力时显示「需要更新 Aroha」。

同一个页面会出现在 Mac 的窗口、手机和以后的网页里，所以**一开始就要把宽窄两种排法一起设计**，不能先做 Mac 再去挤手机：

- 按 `page.width` 排，不按平台判断。小于 480 用手机的排法，再宽用桌面的排法。最窄按 335 检查，这是 iPhone SE 的内容宽度；以 375 到 440 宽的手机看着舒服为准。
- 手机上先保住用户最想看的那一项，放不下的换行、收起或放到点开之后，不要把字挤成「…」，也不要缩小字号。
- 手机上一屏要能看到足够多的内容。一天、一部作品占满一屏，就该换成更紧凑的列表。
- 只能靠鼠标悬停才看得到的内容，在手机上要有别的办法看到。
- 用不了的平台写进 `platforms`，不要留一个打不开的页面。

提交新页面时附上 335、390 和 900 三种宽度的截图，并说明在真机上试过哪些。

### 不用另外声明的能力

在 `requires` 里写上要用的，不用另外声明，非官方模块也能用：

| 值 | 用途 |
|---|---|
| `actions` | [登记动作和口令](SCRIPT_API.md#动作和口令)，让用户用嘴说、用 `aroha` 命令或通过 AI 助手调用，也能调用播放器的动作 |
| `skins` | [提供皮肤](SCRIPT_API.md#皮肤)，可以带一张插图 |
| `player.buttons` | [播放器里的按钮和小面板](SCRIPT_API.md#播放器按钮) |
| `home` | [首页栏目](SCRIPT_API.md#首页栏目) |
| `detail` | [作品详情页里的内容](SCRIPT_API.md#详情页内容) |
| `subtitles` | [读取和添加字幕](SCRIPT_API.md#正在播放的字幕)，在播放器的字幕面板里加一栏 |
| `danmaku` | [替换弹幕的文字](SCRIPT_API.md#弹幕)，如翻译 |
| `cache` | [存下重新生成很费时间的内容](SCRIPT_API.md#缓存)，卸载模块时删除 |

### service

让 Aroha 替模块安装并运行一个程序。目前只有 `"ani-rss"`，用来下载番剧，用法见[脚本接口](SCRIPT_API.md#下载番剧的程序)。要同时在 `requires` 里写 `"service"`，只写一处通不过检查。

**只有从「发现」安装的 `aroha.anirss` 能用。** 这个程序会一直下载和上传，所以别的模块写了不收录，拖进来的文件夹也装不上，编号相同也一样。

联调时用 Debug 编译的 Aroha，可以直接拖进来。用正式版要先退出，再带参数打开，只对这一次有效：

```bash
open -a Aroha --args --allow-local-services
```

卸载联调用的模块，会把装好的程序一起删掉，订阅和番剧留下。

### ai

用用户在「设置 → AI 服务」里填的服务来翻译或识别语音，用法见[脚本接口](SCRIPT_API.md#ai-服务)。写 `["chat"]`、`["transcribe"]` 或两个都写，并且同时在 `requires` 里写 `"ai"`，只写一处通不过检查。

**只有从「发现」安装的官方模块能用**，因为调用会花用户的钱。第一次安装前会显示「你在设置里填的 AI 服务，可能产生费用」。联调方法和 `service` 一样。

译文由模型生成，个别句子可能译错。

### config

最多 48 项，应用会自动生成设置界面。

| 字段 | 说明 |
|---|---|
| `key` | 编号，只用字母、数字、`_` 和 `-`，不能是 `enabled`。发布后不要改，否则用户存过的设置会丢 |
| `title` | 显示的名称 |
| `help` | 可省略，补充说明 |
| `type` | `toggle` 开关，`text` 文字，`secret` 密钥，`number` 数字，`slider` 滑块，`choice` 单选 |
| `defaultValue` | 可省略，一律写成文字，如 `"true"`、`"12"`。`secret` 不能有 |
| `min` `max` `step` | 用于 `number` 和 `slider`。`slider` 不写时是 0 到 1 |
| `options` | `choice` 必填：`[{ "value": "a", "label": "选项甲" }]` |

## 申请成为官方模块

1. Fork [Aroha](https://github.com/asashiki/aroha)，把两个文件放进 `modules/英文短名.arohaplugin/`。
2. 执行 `node Tools/build-catalog.mjs`，把两份生成的目录一起提交。
3. 提 [Pull Request](https://github.com/asashiki/aroha/compare)，写明用途、许可证、访问哪些网站、读取哪些记录、发送什么数据、怎么测试。

合并后随官网发布，以后每次更新也走这个流程。模块在应用里的先后由维护者在 `Tools/build-catalog.mjs` 的 `order` 里决定，没写的排在最后。

Aroha 2.0.4 到 2.0.8 仍会读取官方目录，但不认识 `hosts`、`access`、`service`、`ai`、`platforms` 和 `minAppVersion`。官方模块不能靠这几个字段挡住旧版。`requires` 可以：写上旧版没有的能力，如 `pages`，旧版就装不了。

## 分享

网页按钮可以指向 `aroha://modules/mira.subs`，把最后一段换成你的模块 ID。它只会打开对应的模块，要不要安装由用户决定。

## 维护者

### 下架一个模块

在 `modules/takedowns.json` 的 `modules` 里加一项：

```json
{ "id": "mira.subs", "reason": "会上传观看记录", "repo": "mira/aroha-subs" }
```

| 字段 | 说明 |
|---|---|
| `id` | 模块 ID |
| `reason` | 原因，最多 100 个字符，会原样显示给用户 |
| `fixedIn` | 可省略。低于这个版本的才算下架 |
| `repo` | 可省略。整个仓库不再收录，换 ID、改名都没用。不能和 `fixedIn` 一起写 |

执行 `node Tools/build-catalog.mjs`，提交并推送到 main。官网发布后，装过目录模块的应用每天最多检查一次，打开「发现」时也会检查。恢复上架就删掉这一项。

手动安装的本地模块不受名单影响。

### 收录工作流

[`modules.yml`](../.github/workflows/modules.yml) 在推送到 main 时、每 3 小时，或手动运行时发布整个官网。生成的文件只在官网上，不进仓库：

- `modules/community.json`：非官方目录
- `modules/community-ids.json`：登记表，记着每个 ID 归哪个仓库、发布过的最高版本和内容校验值
- `modules/community/<ID>/<commit>/`：脚本和许可证
- `data/schedule.json`：番剧时间表的数据，每天更新一次。更新失败时沿用官网上的那一份，不影响模块目录
- `data/ratings/`：动画评分排行的数据，每天更新一次，更新失败时同样沿用上一份。来源和算法见 [RATINGS.md](RATINGS.md)

**Settings → Pages 的 Source 必须一直是 GitHub Actions。** 改回分支发布会清掉这些文件。

**首次运行**：在 Actions 里手动运行 Modules，勾选「首次运行」。只做这一次。

以后每次运行都先读官网上的结果，读不到就停止发布，官网保持原样。刚发布过时会先等 10 分钟，让缓存过期。

登记表丢了：先确认上面的 Source，再打开 14 天内最近一次成功的运行，重新执行其中的 Publish site。不要勾选「首次运行」，那样 ID 会重新分配。

GitHub 会在仓库 60 天没有动静后停掉定时运行，到 Actions 页面重新启用即可。

改动收录规则后运行：

```bash
node Tools/build-catalog.mjs --check
node Examples/check-modules.mjs
```
