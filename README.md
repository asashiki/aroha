<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/icon_128x128.png" width="84" alt="Aroha 小电视">
</p>
<h1 align="center">Aroha</h1>
<p align="center">
  <strong>为 Mac 打造的轻量影音播放器</strong><br>
  本地视频和媒体库，打开就能看。追番、弹幕、动画增强，按需开启。
</p>
<p align="center">
  <a href="https://github.com/asashiki/aroha/releases/latest"><strong>下载 macOS 版</strong></a>　·　
  <a href="https://aroha.win">官网</a>　·　
  <a href="https://aroha.win/#module-center">模块中心</a>　·　
  <a href="docs/MODULES.md">开发插件</a>
</p>
<p align="center"><sub>macOS 14+　 /　 Apple Silicon　 /　 Swift 6 + libmpv　 /　 GPLv3</sub></p>

![Aroha 播放窗口，海面上的白帆和远处的灯塔，下方是播放控制栏](docs/screenshots/player.webp)

## 从本地文件到媒体库

把视频拖进窗口，或者按 **⌘O** 打开本地文件，无需登录。也可以连接 **Emby、Jellyfin 或 Plex**，从上次停下的地方继续。

- **双字幕**　上方中文，下方英文。选好后，换集时自动沿用这部作品的字幕偏好。
- **连播**　在「更多」里分别设置跳片头、跳片尾和自动连播。想听完这集的片尾曲？倒计时结束前点 × 就好。
- **截图**　按 **S** 截下当前画面。在预览里切换弹幕、水印和可分离的字幕，再复制或分享。

<details>
<summary><strong>安装、首次打开与更新</strong></summary>

- [下载最新正式版](https://github.com/asashiki/aroha/releases/latest) · [SHA-256 校验文件](https://github.com/asashiki/aroha/releases/latest/download/SHA256SUMS.txt) · [历史版本](https://github.com/asashiki/aroha/releases)

在发布页的 Assets 中选择文件名以 `-macOS-arm64.dmg` 结尾的安装包。打开镜像，把 `Aroha.app` 拖入「应用程序」。如需校验，在终端输入 `shasum -a 256 `，拖入下载的 DMG 并按回车，与同版 `SHA256SUMS.txt` 中该文件的摘要比对。

**从 v2.0.0 升级** 时，先退出 Aroha，再按上面的步骤手动替换一次，无需删除配置。之后可用「Aroha → 检查更新」，或在「设置 → 关于」管理自动检查和「自动下载并在退出时安装」。播放期间会延后自动提醒。

直装包使用临时签名，未经过 Apple 公证。若 macOS 无法验证开发者，确认下载来源和校验值后，可按 [Apple 的说明](https://support.apple.com/zh-cn/102445) 在「系统设置 → 隐私与安全性」中允许打开。若提示文件损坏，先重新下载并校验。

</details>

## 想用什么，就加什么

在「模块 → 已安装」里，六个随应用提供的模块都可以单独开关。比如只开 Bangumi 记录追番进度，或者给喜欢的番单独选一套超分和补帧配置。

![已安装的六个模块及独立开关，包含超分与补帧、弹幕、Bangumi、离线预补帧、离线下载和 AniSkip](docs/screenshots/installed.png)

<details>
<summary>查看六个模块的用途和默认开关</summary>

| 模块 | 分类 | 默认启用 | 说明 |
| --- | --- | :---: | --- |
| **Aroha 超分与补帧** | 画面 | 是 | 基于 [aroha-anime-engine](https://github.com/asashiki/aroha-anime-engine) 的 Apple Silicon 动画超分与补帧引擎，支持自动配方、原画对比与单番记忆 |
| **弹幕** | 弹幕 | 是 | 自动匹配剧集加载弹弹play 与自建源弹幕，支持避让字幕、繁转简与手动检索 |
| **Bangumi 追番** | 追番 | 是 | 侧栏追番列表与首页货架、详情页评分与集数进度展示、看完自动同步标记 |
| **AniSkip 片头片尾** | 工具 | 是 | 自动跳过默认关闭。开启后优先采用片源章节或媒体库标记，缺少对应区间时才按本季的 MAL 编号和集号查询 |
| **离线预补帧** | 画面 | 否 | 提前对选定动画单集进行系统级离线补帧缓存，播放时降低实时功耗与发热 |
| **离线下载** | 工具 | 否 | 将剧集下载至本机离线观看，播放时自动优先读取本地缓存文件 |

</details>

### 去「发现」逛逛

在「模块 → 发现」点一下「安装」，不用重启。播放时打开「更多」，就能找到这两个小工具。

| 模块 | 什么时候用 |
| --- | --- |
| [回看一句](modules/replay.arohaplugin) | 漏听一句对白时回退 5 秒，暂停时也能用。 |
| [睡眠定时](modules/sleep-timer.arohaplugin) | 睡前看一集，默认 30 分钟后暂停。时间可以自己改。 |

**还有 14 个模块在计划中。** 我们想让你点字幕查词、把喜欢的台词做成分享卡，也想让你和远方的朋友一起看同一集。下图带「安装」按钮的模块已可使用，标着「计划中」的还在路上。

![发现页实拍。前两张卡片可以安装，其余 14 张标有计划中，涵盖字幕、追番、画面、工具和社交](docs/screenshots/discover.png)

<details>
<summary>展开 14 个计划中模块的完整说明</summary>

| 模块 | 分类 | 说明 |
| --- | --- | --- |
| **Kitsunekko 日语字幕** | 字幕 | 专注匹配日语动画原文字幕，适合生肉与纯日语片源 |
| **双字幕与查词** | 字幕 | 同时显示双语外挂字幕，暂停或悬停即可点词查词典并导出 Anki 生词卡 |
| **AI 实时双语字幕翻译** | 字幕 | 接入自定义模型接口，将日语或外语字幕实时翻译为目标语言 |
| **全球评分聚合** | 追番 | 聚合 Bangumi、MAL、AniList、Filmarks 与 TMDB 多平台评分与榜单，详情页横向对比全球口碑 |
| **番剧放送时间表** | 追番 | 在侧边栏新增每日新番更新日历与开播追更视图 |
| **一键追番洗版** | 追番 | 一键订阅新番，自动多源检索去重、按偏好字幕组智能洗版并重命名入库 |
| **ANI-RSS 自动追更** | 追番 | 对接 RSS 番剧订阅源与自动入库联动 |
| **名场面台词卡** | 追番 | 截取当前帧与精准字幕生成台词卡片，结合心情标签沉淀个人追番资产与年度回顾 |
| **观影手记与评论** | 追番 | 记录每部作品的观影笔记、短评与个人评分 |
| **收藏与片单追踪** | 追番 | 自定义片单、想看清单与跨服务器收藏追踪 |
| **更多动漫滤镜** | 画面 | 风格化与胶片质感滤镜扩展，持续调校中 |
| **本地与网盘库** | 工具 | 直连 SMB、WebDAV 与本地文件夹，自动刮削番剧元数据并生成海报墙，无需自建媒体服务器 |
| **CLI 与 MCP 控制面** | 工具 | 通过命令行与外部自动化工具控制播放与检索媒体库 |
| **一起看** | 社交 | 与朋友通过局域网或中继服务器同步观看同一部影片 |

</details>

有自己的想法？可以从 [一个最小脚本](Examples/hello.arohaplugin) 开始，写好后按[上架指南](docs/MODULES.md)提交到公共目录。也欢迎在 [Issues](https://github.com/asashiki/aroha/issues) 里聊聊你最想用的模块。

## 截图和本地观看记录

每年最后七天，Aroha 会送来一张年末放映邀请。哪一月看得最多，哪个时段看得最久，哪部作品陪你度过了最多时光？在「Aroha → 年度回顾」里翻翻这一年的记录。

<p align="center">
  <img src="docs/screenshots/year-cover.webp" width="49%" alt="Aroha 年度回顾的冬夜邀请函">
  <img src="docs/screenshots/year-hours.webp" width="49%" alt="年度回顾中按小时展示的观看时长分布，使用示例数据">
</p>
<p align="center"><sub>年度回顾示例 · 图中使用虚构的观看数据</sub></p>

<details>
<summary>截图快捷键、记录存放和联网说明</summary>

12 月 25–31 日，在本机有观看记录且未播放时，应用会提醒一次。次年 1 月还能回看上一年。示例不会写入个人记录。

播放时按 **S** 截图，按 **⇧S** 切换字幕。「设置 → 截图」可更换单键、停用单键或恢复默认，原有的 **⇧⌘S** 始终可用。开启水印后，右下角显示片名、可用的季集信息和截图时的影片时间。

播放器会在本机保存影片名称（本地视频使用文件名）、季集和题材（如有）、观看时段、倍速、进度及完播情况，供个人统计使用。观看记录库不保存播放地址、完整文件路径或登录凭据，也不会上传到 Aroha 服务器。连接媒体库后，播放器仍会向对应服务器同步续播进度。启用 Bangumi 自动标记、在线弹幕或 AniSkip 时，相应模块会访问各自的服务。

数据库位于 `~/Library/Application Support/Aroha/viewing-history.sqlite`，独立于缓存。更换应用和清理缓存均保留记录。不同设备的记录各自独立。

</details>

## 播放内核与开发

Aroha 用 **SwiftUI 和 AppKit** 构建原生界面，使用 **libmpv** 播放视频，支持 H.264、HEVC、AV1、HDR、ASS 特效字幕和多音轨。硬件解码能力取决于设备和片源。

[动画增强引擎](https://github.com/asashiki/aroha-anime-engine) 提供 Anime4K、ArtCNN、NVScaler 等着色器和基于 VideoToolbox 的补帧。画面模块会根据片源、屏幕和播放倍速调整策略。

<details>
<summary>查看 Swift 包结构和插件扩展点</summary>

项目以 Swift Package 组织为六个模块。App Target（`App/`）负责应用装配、模块注册和 Sparkle 更新。

```text
App/ (Aroha.app)
 ├── ArohaUI         主窗口壳、首页、媒体库、详情页、搜索、设置、模块中心、播放界面
 ├── ArohaPlugins    内置功能模块（Aroha 超分与补帧、弹幕、Bangumi、离线预补帧、离线下载）
 ├── ArohaPluginSDK  ArohaPlugin 协议、PluginManifest、PluginHost、扩展槽与 JS 脚本运行时
 ├── ArohaPlayer     MpvEngine 异步封装、VideoSurface 渲染层、PlayerModel、播放会话回报
 ├── ArohaDesign     设计 Token、主题状态、海报卡/货架/控件组件、Nuke 图片管线
 └── ArohaCore       媒体模型、Emby / Jellyfin / Plex 客户端、多账号凭证、SQLite 缓存与日志
```

### 插件扩展槽（`ArohaPluginSDK`）

内置 Swift 插件可按需使用以下扩展点。

- 侧边栏页面（`SidebarPage`）与首页货架（`HomeShelf`）
- 详情页评分徽章（`DetailBadge`）与扩展区块（`DetailSection`）
- 播放器底栏控件（`PlayerControl`）、更多菜单与右键菜单（`PluginMenuItem`）
- 视频浮层（`PlayerOverlay`）、外挂轨道注入、条目右键动作及播放生命周期钩子

外部脚本通过 [脚本接口 v1](docs/SCRIPT_API.md) 声明所需能力。Mac 端用 JavaScriptCore 执行 `main.js`，可注册菜单、播放事件、文字浮层、外挂轨道和片段查询。参见[最小示例](Examples/hello.arohaplugin)和[随包提供的 AniSkip 脚本](Resources/Plugins/aniskip.arohaplugin)。AniSkip 查询只发送 MAL 编号、集号和查询参数，不发送片名或播放地址。可在模块页停用或按季补充编号。

</details>

## 本地构建

<details>
<summary>展开环境要求、构建命令和打包步骤</summary>

### 环境要求

- macOS 14.0+（Apple Silicon）
- Xcode 16+（Swift 6.0 工具链）
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)（用于根据 `project.yml` 生成 `Aroha.xcodeproj`）
- 同级目录需准备 `../aroha-mpv-build` 本地 Swift Package（提供 `MPVKit` 二进制框架，用于链接带 `vtinterp` 补帧支持的 `libmpv`）

### 运行单元测试与构建

```bash
# 运行核心模块单元测试
swift test

# 生成 Xcode 工程并构建 Aroha.app（支持 Debug / Release，默认 Debug）
./Tools/build.sh Debug
```

构建产物输出至：

```text
.dd/Build/Products/Debug/Aroha.app
```

若只需验证单个 Swift Package 模块或运行无界面探针工具：

```bash
# 编译单个模块
swift build --target ArohaCore

# 运行无界面媒体服务器 / libmpv 探针
swift run aroha-probe
```

### 制作带更新的直装包

在 `project.yml` 递增构建号和版本号，执行 `Tools/package-release.sh`。需要本机钥匙串里的应用专用 Sparkle 签名密钥。脚本会编译 Release，检查包签名，生成 DMG、签名的 `appcast.xml` 和校验文件，并验证更新签名。私钥不随代码或安装包分发。

将输出目录中的三个文件一起作为 GitHub Release 的附件，标签取 `v` 加版本号。更新器从最新正式版读取清单。发布前用上一版安装测试，确认重启后账号、偏好和播放数据仍在。Sparkle 更新签名和 Apple Developer ID 签名、公证各自独立。默认临时签名没有 Team ID，使用 `App/ArohaLocal.entitlements` 允许载入内嵌框架。使用 Developer ID 时应同时改用 `App/Aroha.entitlements` 以启用库验证。

</details>

## 相关项目

- **[aroha-anime-engine](https://github.com/asashiki/aroha-anime-engine)** — Apple Silicon 动画超分、GLSL 着色器与 VideoToolbox 补帧引擎研究与实现。

## 开源许可

本项目采用 [GNU General Public License v3.0](LICENSE) 开源许可发布。
