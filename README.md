<p align="center">
  <img src="docs/screenshots/aroha.svg" width="84" height="84" alt="Aroha 小电视">
</p>
<h1 align="center">Aroha</h1>
<p align="center">
  <strong>可以自由搭配模块的轻量影音播放器</strong><br>
  本地视频和媒体库，打开就能看。追番、弹幕、动画增强，按需开启。
</p>
<p align="center">
  <a href="https://aroha.win/videos/aroha.mp4"><strong>▶ 播放宣传片 · 24 秒</strong></a>　·　
  <a href="https://github.com/asashiki/aroha/releases/latest"><strong>下载</strong></a>　·　
  <a href="https://aroha.win">官网</a>　·　
  <a href="https://aroha.win/#module-center">模块中心</a>　·　
  <a href="docs/MODULES.md">开发插件</a>
</p>

[![Aroha 播放动画片段时的窗口与播放控制栏，点击观看宣传片](docs/screenshots/player.webp)](https://aroha.win/videos/aroha.mp4)

## 从本地文件到媒体库

把视频拖进窗口，或者按 **⌘O** 打开本地文件，无需登录。也可以连接 **Emby、Jellyfin 或 Plex**，从上次停下的地方继续。

- **双字幕**　上方中文，下方英文。选好后，换集时自动沿用这部作品的字幕偏好。
- **连播**　在「更多」里分别设置跳片头、跳片尾和自动连播。想听完这集的片尾曲？倒计时结束前点 × 就好。
- **截图**　按 **S** 截下当前画面。在预览里切换弹幕、水印和可分离的字幕，再复制或分享。

<details>
<summary><strong>安装、首次打开与更新</strong></summary>

当前安装包适用于搭载 Apple Silicon 的 Mac，需要 macOS 14 或更高版本。

- [下载最新正式版](https://github.com/asashiki/aroha/releases/latest) · [SHA-256 校验文件](https://github.com/asashiki/aroha/releases/latest/download/SHA256SUMS.txt) · [历史版本](https://github.com/asashiki/aroha/releases)

在发布页的 Assets 中选择文件名以 `-macOS-arm64.dmg` 结尾的安装包。打开镜像，把 `Aroha.app` 拖入「应用程序」。如需校验，在终端输入 `shasum -a 256 `，拖入下载的 DMG 并按回车，与同版 `SHA256SUMS.txt` 中该文件的摘要比对。

**从 v2.0.0 升级** 时，先退出 Aroha，再按上面的步骤手动替换一次，无需删除配置。从 v2.0.8 起，在「设置 → 关于」可开关自动更新。无论自动检查还是点击「检查更新」，发现新版都会直接下载并安装。播放期间会等到退出播放页再重启。

直装包使用临时签名，未经过 Apple 公证。若 macOS 无法验证开发者，确认下载来源和校验值后，可按 [Apple 的说明](https://support.apple.com/zh-cn/102445) 在「系统设置 → 隐私与安全性」中允许打开。若提示文件损坏，先重新下载并校验。

</details>

## 想用什么，就加什么

在「模块 → 已安装」里，六个内置模块都可以单独开关。比如只开 Bangumi 记录追番进度，或者给喜欢的番单独选一套超分和补帧配置。

![六个内置模块及独立开关，包括超分与补帧、弹幕、Bangumi、离线预补帧、离线下载和一起看](docs/screenshots/installed.png)

<details>
<summary>查看六个内置模块的用途和默认开关</summary>

| 模块 | 分类 | 默认启用 | 说明 |
| --- | --- | :---: | --- |
| **Aroha 超分与补帧** | 画面 | 是 | 基于 [aroha-anime-engine](https://github.com/asashiki/aroha-anime-engine) 的 Apple Silicon 动画超分与补帧引擎，支持自动配方、原画对比与单番记忆 |
| **弹幕** | 弹幕 | 是 | 自动匹配剧集加载弹弹play 与自建源弹幕，支持避让字幕、繁转简与手动检索 |
| **Bangumi 追番** | 追番 | 是 | 侧栏追番列表与首页货架、详情页评分与集数进度展示、看完自动同步标记 |
| **离线预补帧** | 画面 | 否 | 提前对选定动画单集进行系统级离线补帧缓存，播放时降低实时功耗与发热 |
| **离线下载** | 工具 | 否 | 将剧集下载至本机离线观看，播放时自动优先读取本地缓存文件 |
| **一起看** | 社交 | 否 | 和朋友同步看同一集，可以连麦和打字。连麦时彼此能看到 IP 地址 |

</details>

### 在「发现」里按需安装

打开[模块中心](https://aroha.win/#module-center)，或在 Aroha 的「模块 → 发现」点「安装」。装好就能用，不用重启。需要停用或卸载时，打开「已安装」里的模块配置。

| 模块 | 安装后怎么用 |
| --- | --- |
| [番剧时间表](modules/schedule.arohaplugin) | 侧边栏多一页，从今天往下列出每天更新的番，突出你在追的。点一部打开媒体库里的这部作品，没有就打开它的 Bangumi 网页。 |
| [观看统计](modules/stats.arohaplugin) | 侧边栏多一页，按周、月、年查看看了多久、看得最多的作品和常看的时段，可以生成分享图。 |
| [AniSkip 片头片尾](modules/aniskip.arohaplugin) | 在播放器「更多」里开启自动跳过片头或片尾。片源和媒体库缺少相应标记时，AniSkip 会按本季的 MAL 编号和集号查找时间段。从旧版升级后，安装即可沿用原来的编号。 |
| [动漫滤镜](modules/filters.arohaplugin) | 启用「Aroha 超分与补帧」后，在「画面 → 滤镜」选择赛璐璐或油画，随时切回原画对比。鲜明、暖调、冷调和黑白仍然内置。 |
| [自动追番](modules/anirss.arohaplugin) | 选一部番，新一集出来就自动下载，下载好直接在 Aroha 里看。第一次使用要下载约 115 MB，装好约占 240 MB。下载时会同时上传给别人，退出 Aroha 就停。 |

「番剧时间表」和「观看统计」需要 2.1.0 或更新的版本，「自动追番」需要 2.2.0 或更新的版本。

同一帧海景在 Aroha 里的三种效果。点开大图，可以对比云层的明暗和远处的灯光。

| 原画 | 赛璐璐 | 油画 |
| :---: | :---: | :---: |
| [![原画](docs/screenshots/original.png)](docs/screenshots/original.png) | [![赛璐璐](docs/screenshots/cel.png)](docs/screenshots/cel.png) | [![油画](docs/screenshots/oil.png)](docs/screenshots/oil.png) |

下图是 v2.0.6 的「发现」页，之后又上架了新模块。

![v2.0.6 的发现页，可以安装 AniSkip 片头片尾和动漫滤镜](docs/screenshots/discover.png)

<details>
<summary>展开 10 个计划中模块的完整说明</summary>

| 模块 | 分类 | 说明 |
| --- | --- | --- |
| **Kitsunekko 日语字幕** | 字幕 | 专注匹配日语动画原文字幕，适合生肉与纯日语片源 |
| **双字幕与查词** | 字幕 | 同时显示双语外挂字幕，暂停或悬停即可点词查词典并导出 Anki 生词卡 |
| **AI 实时双语字幕翻译** | 字幕 | 接入自定义模型接口，将日语或外语字幕实时翻译为目标语言 |
| **全球评分聚合** | 追番 | 聚合 Bangumi、MAL、AniList、Filmarks 与 TMDB 多平台评分与榜单，详情页横向对比全球口碑 |
| **一键追番洗版** | 追番 | 一键订阅新番，自动多源检索去重、按偏好字幕组智能洗版并重命名入库 |
| **名场面台词卡** | 追番 | 把喜欢的画面和台词做成可以收藏、分享的卡片 |
| **观影手记与评论** | 追番 | 记录每部作品的观影笔记、短评与个人评分 |
| **收藏与片单追踪** | 追番 | 自定义片单、想看清单与跨服务器收藏追踪 |
| **本地与网盘库** | 工具 | 直连 SMB、WebDAV 与本地文件夹，自动刮削番剧元数据并生成海报墙，无需自建媒体服务器 |
| **CLI 与 MCP 控制面** | 工具 | 通过命令行与外部自动化工具控制播放与检索媒体库 |

</details>

有自己的想法？可以从[一个最小脚本](Examples/hello.arohaplugin)开始。写好 `manifest.json` 和 `main.js`，加上许可证，给 GitHub 仓库加标签 `aroha-module`，就会出现在「发现」的非官方区，详见[上架指南](docs/MODULES.md)。非官方模块没有人审核，安装前会列出它要访问的网站。也欢迎在 [Issues](https://github.com/asashiki/aroha/issues) 里聊聊你最想用的模块。

## 截图和本地观看记录

<details>
<summary>截图快捷键、记录存放和联网说明</summary>

播放时按 **S** 截图，按 **⇧S** 切换字幕。「设置 → 截图」可更换单键、停用单键或恢复默认，原有的 **⇧⌘S** 始终可用。开启水印后，右下角显示片名、可用的季集信息和截图时的影片时间。

播放器会在本机保存片名（本地视频用文件名）、季集、题材、年份、观看时段、倍速、进度和是否看完，供个人统计使用。来自媒体库的影片还会保存服务器、条目和剧集的编号，以及 TMDB、Bangumi 等外部编号，重建媒体库或更换服务器后仍能认出同一部作品。记录里没有播放地址、完整文件路径和登录凭据，也不会上传到 Aroha 服务器。

播放到 90% 后再正常播放几秒，或者播到片尾后跳过，就算看过，直接拖过去不算。续播进度和看过标记会同步到对应的媒体服务器，启用 Bangumi 后看过标记也会同步过去。断网时先存在本机，恢复后再发。在线弹幕和 AniSkip 会访问各自的服务。

观看记录在 `~/Library/Application Support/Aroha/viewing-history.sqlite`，作品和看过标记在同一文件夹的 `works.sqlite`，都独立于缓存，更换应用和清理缓存时会保留。第一次补写旧记录前会留一份备份。不同设备的记录各自独立。

</details>

## 播放内核与开发

Aroha 目前提供 macOS 版，其他平台在计划中。脚本模块和模块目录按通用格式设计，以后各平台都能使用。macOS 版的界面使用 **SwiftUI 和 AppKit**，播放内核是 **libmpv**，支持 H.264、HEVC、AV1、HDR、ASS 特效字幕和多音轨。硬件解码能力取决于设备和片源。

[动画增强引擎](https://github.com/asashiki/aroha-anime-engine) 提供 Anime4K、ArtCNN、NVScaler 等着色器和基于 VideoToolbox 的补帧。画面模块会根据片源、屏幕和播放倍速调整策略。[观看 12 秒画质对比 ↗](https://aroha.win/videos/engine.mp4)

<details>
<summary>查看 Swift 包结构和插件扩展点</summary>

项目以 Swift Package 组织为六个模块。App Target（`App/`）负责应用装配、模块注册和 Sparkle 更新。

```text
App/ (Aroha.app)
 ├── ArohaUI         主窗口壳、首页、媒体库、详情页、搜索、设置、模块中心、播放界面
 ├── ArohaPlugins    内置功能模块（Aroha 超分与补帧、弹幕、Bangumi、离线预补帧、离线下载、一起看）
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

外部脚本通过 [脚本接口 v1](docs/SCRIPT_API.md) 声明所需能力、要访问的网站和要读取的记录，没声明的都用不了。当前版本用 JavaScriptCore 执行 `main.js`，可注册侧边栏页面、菜单、播放事件、文字浮层、外挂字幕、片段查询和画面滤镜。参见[最小示例](Examples/hello.arohaplugin)、[番剧时间表](modules/schedule.arohaplugin)、[AniSkip](modules/aniskip.arohaplugin) 和[动漫滤镜](modules/filters.arohaplugin)。AniSkip 查询只发送 MAL 编号、集号和查询参数，不发送片名或播放地址。可在模块页停用或按季补充编号。

</details>

## 本地构建

<details>
<summary>展开环境要求、构建命令和打包步骤</summary>

### 环境要求

- Apple 芯片的 Mac，macOS 14 或更新版本
- Xcode 26 或更新版本，离线预补帧需要 macOS 26 SDK

XcodeGen 和其他依赖会自动下载。

### 运行单元测试与构建

```bash
swift test              # 单元测试
Tools/build.sh Debug    # 生成 Aroha.app，也可以传 Release
```

构建产物输出至：

```text
.dd/Build/Products/Debug/Aroha.app
```

默认使用公开的 [mpv-build](https://github.com/edde746/mpv-build/tree/101582ab6a0d162e57e8eac29dd00eadf42a18c3)，可以正常播放，没有实时补帧和神经网络超分。`Tools/build.sh` 开头会写明链接的是哪一个 libmpv。

只验证单个 Swift 模块，或者运行无界面探针：

```bash
# 编译单个模块
swift build --target ArohaCore

# 运行无界面媒体服务器 / libmpv 探针
swift run aroha-probe
```

### 制作带更新的直装包

官方安装包使用带补丁的 libmpv，需要在同级目录准备 [aroha-anime-engine](https://github.com/asashiki/aroha-anime-engine) 和 mpv 源树 `aroha-mpv-build`。参考[引擎集成说明](https://github.com/asashiki/aroha-anime-engine/blob/a6a1ed5/plugin/README.md)。基于 [mpv-build 101582a](https://github.com/edde746/mpv-build/tree/101582ab6a0d162e57e8eac29dd00eadf42a18c3)，将两份补丁放入 `patches/mpv/pool/` 并依序追加到 `series.apple`，构建 macOS libmpv。MPVKit 需链接 CoreML，Libmpv 二进制目标应指向 `dist/release/xcframework/Libmpv.xcframework`。升级引擎时，核对双架构构建产物后更新 [Tools/verify-release-engine.sh](Tools/verify-release-engine.sh) 的引擎版本与库摘要。

1. 在 `CHANGELOG.md` 写好新版本的内容和日期，在 `project.yml` 递增版本号和构建号，然后提交。
2. 执行 `Tools/package-release.sh`。脚本要求代码已全部提交，会编译 Release，检查引擎、模型、着色器、字体和包签名，生成 DMG、签名的 `appcast.xml` 和校验文件，附上内置 `transmission-daemon` 的官方源码包、补丁和编译脚本，并验证更新签名。需要本机钥匙串里的 Sparkle 签名密钥，私钥不随代码或安装包分发。
3. 挂载 DMG，用带音轨、持续运动的 SDR 样片检查实际渲染后端、补帧和丢帧。下面是 M5 Mac 的 24 fps 片源示例。工具只运行隔离副本，音频输出到空设备；音画时钟差不能代替听感验收。

   ```bash
   bash Tools/verify-release-engine.sh /Volumes/Aroha/Aroha.app
   python3 Tools/check-release-playback.py /Volumes/Aroha/Aroha.app clip720.mkv --expect-backend ane-m5 --require-audio
   python3 Tools/check-release-playback.py /Volumes/Aroha/Aroha.app clip1080.mkv --tier artcnn --expect-backend ane-artcnn --require-audio
   ```

4. 用上一版安装测试更新，确认重启后账号、偏好和播放数据仍在。
5. 推送到 main，等自动检查通过，执行 `Tools/publish-release.sh build/v版本-构建号` 预览标题和说明。确认后加上 `--publish` 发布，标签、标题和附件由脚本统一生成。

应用只有正式版，更新器从最新的 Release 读取清单，所以发布后所有开着自动更新的用户都会收到。Sparkle 更新签名和 Apple Developer ID 签名、公证各自独立。默认临时签名没有 Team ID，使用 `App/ArohaLocal.entitlements` 允许载入内嵌框架。使用 Developer ID 时应同时改用 `App/Aroha.entitlements` 以启用库验证。

</details>

## 相关项目

- **[aroha-anime-engine](https://github.com/asashiki/aroha-anime-engine)** — Apple Silicon 动画超分、GLSL 着色器与 VideoToolbox 补帧引擎研究与实现。

## 开源许可

本项目采用 [GNU General Public License v3.0](LICENSE) 开源许可发布。
