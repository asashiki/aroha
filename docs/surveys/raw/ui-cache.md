# 大调查（Deep Survey）聚合调研报告

- **调研主题**：为一款 macOS (Apple Silicon) 原生动画播放器做竞品调研：对比 Emby/Jellyfin 客户端与动画播放器的 UI 结构、多服务器管理、本地元数据缓存策略。对象：IINA (github iina/iina，macOS 原生窗口/OSD/插件系统/JavaScript 插件 API)、Animeko (open-ani/animeko，Bangumi 条目与单集映射、弹幕渲染、追番进度同步、Kotlin Multiplatform 架构)、Hills (iOS/macOS Emby 客户端，多服独立+全局搜索)、Infuse (元数据库缓存、继续观看秒开)、VidHub、AfuseKt、NipaPlay-Reload (Flutter 弹弹play)、Tsukimi (tsukinaha/tsukimi，GTK4+mpv Emby 客户端，看其缓存与多服务器实现)、Swiftfin (Jellyfin 官方 Swift 客户端)、yetone/magpie (Desktop GUI+CLI+AI Agent 统一设计)。重点：1) 首屏结构（继续观看/最近添加/媒体库）2) 番剧详情页选集动线与季切换 3) 本地缓存机制（SQLite/图片缓存/离线、增量同步、ETag、Emby Items API 的 Fields/EnableImages 参数优化）4) 多服务器切换与跨服搜索实现 5) 用户真实口碑与痛点（X、Reddit、V2EX、HN）6) 各项目 Star、活跃度、License 能否借鉴代码。
- **档位模式**：`deep` · **生成时间**：2026-11-29 22:59:56
- **本地完整归档目录**：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-macos-apple-silicon-emby-jellyfin-052211`

## 通道执行与容错状态
- ✅ **hn** (Hacker News Algolia Official Index (Points + Comments Calibration)) — 成功，耗时 7.38s（HN 帖子 16 条 / 评论 7 条） · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-macos-apple-silicon-emby-jellyfin-052211/channels/hn.md`
- ✅ **github** (GitHub Official Search & REST API (gh CLI)) — 成功，耗时 20.32s（仓库 20 个 / Issue 10 条） · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-macos-apple-silicon-emby-jellyfin-052211/channels/github.md`
- ✅ **agy** (Google Antigravity Subscription (Google Search Grounding)) — 成功，耗时 99.99s · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-macos-apple-silicon-emby-jellyfin-052211/channels/agy.md`
- ✅ **grok** (xAI Grok Subscription (Server-side X Search + Web Search)) — 成功，耗时 196.83s（X 帖子链接 17 条） · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-macos-apple-silicon-emby-jellyfin-052211/channels/grok.md`
- ✅ **codex** (OpenAI ChatGPT Personal Subscription (Server-side web_search)) — 成功，耗时 449.05s（原生搜索 32 次） · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-macos-apple-silicon-emby-jellyfin-052211/channels/codex.md`
- ✅ **github_audit** (GitHub API Second-Pass Repo Verifier) — 成功，耗时 10.88s · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-macos-apple-silicon-emby-jellyfin-052211/channels/github_audit.md`

---

## 各存活通道原始取证汇总（离线兜底拼接）

=== CHANNEL: hn (Hacker News Algolia Official Index (Points + Comments Calibration)) ===
# Hacker News 官方索引与社区热度校准
- 检索词组：`open-ani`, `NipaPlay-Reload`, `macOS Apple Silicon Emby`
- 命中帖子：16 条；一线工程师评论摘录：7 条

## 一、HN 帖子与热度分级
- **[Pirate Weather: A free, open, and documented forecast API](https://news.ycombinator.com/item?id=34329988)** — 🔥 HN 高热讨论 (1149 pts · 195 评论) · 日期: `2023-01-10` · [原文链接](https://pirateweather.net/)
- **[Australian Open resorts to animated caricatures to bypass broadcast restrictions](https://news.ycombinator.com/item?id=42719498)** — 🔥 HN 高热讨论 (247 pts · 130 评论) · 日期: `2025-01-16` · [原文链接](https://www.crikey.com.au/2025/01/16/australian-open-animated-cartoon-caricatures-broadcast-restrictions/)
- **[Why Gooseberry, the open animation film, matters](https://news.ycombinator.com/item?id=7500600)** — ✅ 社区有效讨论 (111 pts · 39 评论) · 日期: `2014-03-31` · [原文链接](http://gooseberry.blender.org/why-gooseberry-matters/)
- **[Show HN: The fastest way to run Mixtral 8x7B on Apple Silicon Macs](https://news.ycombinator.com/item?id=39971102)** — ✅ 社区有效讨论 (18 pts · 22 评论) · 日期: `2024-04-08` · [原文链接](https://news.ycombinator.com/item?id=39971102)
- **[Show HN: OpenAnimation – KMP app for exploring and editing Lottie animations](https://news.ycombinator.com/item?id=45074399)** — 🧩 小范围讨论 (19 pts · 9 评论) · 日期: `2025-08-30` · [原文链接](https://github.com/orispok/OpenAnimationApp)
- **[Show HN: CyberWriter – a .md editor built on Apple's (barely-used) on-device AI](https://news.ycombinator.com/item?id=47833747)** — 🧩 小范围讨论 (15 pts · 6 评论) · 日期: `2026-04-20` · [原文链接](https://cyberwriter.app)
- **[Ask HN: Google took down Chrome Extension without reason. What should I do now?](https://news.ycombinator.com/item?id=17440358)** — 🧩 小范围讨论 (4 pts · 3 评论) · 日期: `2018-07-02` · [原文链接](https://news.ycombinator.com/item?id=17440358)
- **[Show HN: OpenGranola – meeting copilot that searches your notes in real time](https://news.ycombinator.com/item?id=47425646)** — ⚠️ 极低热度 (2 pts · 2 评论；缺乏社区验证) · 日期: `2026-03-18` · [原文链接](https://news.ycombinator.com/item?id=47425646)
- **[Show HN: Covalence – Cross-Client Memory for Claude, Cursor, and MCP (macOS)](https://news.ycombinator.com/item?id=47794883)** — ⚠️ 极低热度 (1 pts · 2 评论；缺乏社区验证) · 日期: `2026-04-16` · [原文链接](https://covalence.app/)
- **[Show HN: Create math animations from text](https://news.ycombinator.com/item?id=40230533)** — ⚠️ 极低热度 (4 pts · 0 评论；缺乏社区验证) · 日期: `2024-05-01` · [原文链接](https://github.com/sdan/openanimator)
- **[Show HN: Minna – On-device semantic search across your own documents (macOS)](https://news.ycombinator.com/item?id=49362669)** — ⚠️ 极低热度 (3 pts · 0 评论；缺乏社区验证) · 日期: `2026-08-19` · [原文链接](https://github.com/impel-intelligence/Minna)
- **[Open Animal Stage – mapped animal brains play a strategy game together](https://news.ycombinator.com/item?id=49795103)** — ⚠️ 极低热度 (2 pts · 0 评论；缺乏社区验证) · 日期: `2026-09-22` · [原文链接](https://pr1nted.itch.io/open-animal-stage)

## 二、HN 评论区实战反馈摘录
- **@tinco** (`2013-11-18`, 讨论串《Australia 'spied on Indonesia President Yudhoyono'》, [链接](https://news.ycombinator.com/item?id=6753944))：If it would be rather awkward if instead of more peace and transparency, the Snowden files would lead to more open animosity and even war. Of course blame should never fall on Snowden, but I think it is a given that close countries spy on each other. Nations act on self interest, it is very important to know what other
- **@tracker1** (`2015-08-03`, 讨论串《The Unemployable Programmer》, [链接](https://news.ycombinator.com/item?id=9999846))：So, they could hire another senior person at 2.5x the pay instead of 3-4 junior devs. The problem is a lot of younger managers don't understand the different in ouput can vary a lot from developer to developer. And on top of that quality output can be far more maintainable. All they care about is # of jira/tfs tickets 
- **@house** (`2015-08-03`, 讨论串《Ask HN: Who is hiring? (August 2015)》, [链接](https://news.ycombinator.com/item?id=9998606))：Revfluence | San Francisco, CA (SF Bay Area) | Full Time (ONSITE, VISA) | http://revfluence.com Interested in joining a well funded, early-stage startup with a small but talented engineering team where you can work in an open and collaborative environment? Revfluence is hiring lead developers! Revfluence is a marketpla
- **@dorianzheng** (`2025-12-13`, 讨论串《BoxLite Love AI agent – SQLite for VMs: embeddable AI agent sandboxing》, [链接](https://news.ycombinator.com/item?id=46251791))：The problem: AI agents are most useful when they have freedom—freedom to write code, install packages, run scripts, explore solutions. But that freedom is dangerous. One hallucinated rm -rf / or a malicious package install, and your host system pays the price. So we restrict them. Limit file access. Disable network. Wh
- **@antonyh** (`2020-08-28`, 讨论串《C++ Lightweight, cross-platform, HTML rendering engine for desktop apps》, [链接](https://news.ycombinator.com/item?id=24303317))：A few things strike me immediately here: 1. Whole sections of the license are missing, such as section 5 - it's just not possible to agree to something in this state. 2. It's governed by the laws of Texas, so internationally that's not going to work - I'd have to hire a lawyer just to figure out what this means 3. Most
- **@bobnarizes** (`2025-11-16`, 讨论串《Show HN: Floxtop – Offline Mac app that organizes files and images by meaning》, [链接](https://news.ycombinator.com/item?id=45944830))：Hi HN, Floxtop is a native macOS app that organizes files and images by their content — not just their names. It runs fully offline on Apple Silicon, with no servers, no cloud, and no data leaving your machine. Problem: My Downloads and Desktop folders would fill up with PDFs, screenshots, and random files, making clea
- **@bobnarizes** (`2025-11-09`, 讨论串《Show HN: Floxtop – Offline Mac app that organizes files and images by meaning》, [链接](https://news.ycombinator.com/item?id=45864951))：Hi HN, Floxtop is a native macOS app that organizes files and images by their content — not just their names. It runs fully offline on Apple Silicon, with no servers, no cloud, and no data leaving your machine. Problem: My Downloads and Desktop folders would fill up with PDFs, screenshots, and random files, making clea

---

=== CHANNEL: github (GitHub Official Search & REST API (gh CLI)) ===
# GitHub 官方索引与热度校准报告
- 检索词组：`open-ani`, `NipaPlay-Reload`, `macOS Apple Silicon Emby`
- 命中去重仓库数：20；高讨论度 Issues 数：10

## 一、仓库热度与维护健康度分级（客观 API 指标）
- **[iina/iina](https://github.com/iina/iina)** — 🔥 主流高热验证 (47365⭐, 今日活跃) · `Swift` · Forks: 3016 · 最近推送: `2026-11-29` · `未归档`
  - 简介：The modern video player for macOS.
- **[yetone/magpie](https://github.com/yetone/magpie)** — 🔥 主流高热验证 (43147⭐, 今日活跃) · `Go` · Forks: 3960 · 最近推送: `2026-11-29` · `未归档`
  - 简介：Pool every plan you pay for — Claude, ChatGPT, Copilot, GLM Coding Plan, Kimi Code and more — and use them in any agent: Claude Code, Codex, Claude Desktop… When one runs out, the next takes over.
- **[open-ani/animeko](https://github.com/open-ani/animeko)** — 🔥 主流高热验证 (22183⭐, 今日活跃) · `Kotlin` · Forks: 675 · 最近推送: `2026-11-29` · `未归档`
  - 简介：集找番、追番、看番的一站式弹幕追番平台，云收藏同步 (Bangumi)，离线缓存，BitTorrent，弹幕云过滤。100% Kotlin/Compose Multiplatform
- **[tsukinaha/tsukimi](https://github.com/tsukinaha/tsukimi)** — 🔥 主流高热验证 (3104⭐, 近2天活跃) · `Rust` · Forks: 202 · 最近推送: `2026-11-27` · `未归档`
  - 简介：A simple third-party Jellyfin client for Linux
- **[amosgyamfi/open-swiftui-animations](https://github.com/amosgyamfi/open-swiftui-animations)** — 🔥 主流高热验证 (5695⭐, 近106天活跃) · `Swift` · Forks: 297 · 最近推送: `2026-08-14` · `未归档`
  - 简介：You don't need an animation library to add a simple effect to your SwiftUI app. Create it yourself with SwiftUI. This repo inspires you to add helpful and expressive SwiftUI animations like loading/progress, looping, on-
- **[AimesSoft/NipaPlay-Reload](https://github.com/AimesSoft/NipaPlay-Reload)** — 🔥 主流高热验证 (1892⭐, 近1天活跃) · `Dart` · Forks: 130 · 最近推送: `2026-11-28` · `未归档`
  - 简介：NipaPlay-Reload 是一个现代化的跨平台本地视频播放器，支持 Windows、macOS、Linux、Android 和 iOS。集成了弹幕显示、多格式字幕支持、多音频轨道切换，新番查看等功能，支持挂载Emby/Jellyfin媒体库。采用 Flutter +rust开发，提供统一的用户体验。
- **[aiqm/torchani](https://github.com/aiqm/torchani)** — ✅ 成熟活跃方案 (568⭐, 近1天活跃) · `Python` · Forks: 141 · 最近推送: `2026-11-27` · `未归档`
  - 简介：TorchANI 2.0 is an open-source library that supports training, development, and research of ANI-style neural network interatomic potentials. It was originally developed and is currently maintained by the Roitberg group.
- **[orispok/OpenAnimationApp](https://github.com/orispok/OpenAnimationApp)** — ✅ 成熟活跃方案 (374⭐, 近195天活跃) · `Kotlin` · Forks: 10 · 最近推送: `2026-05-18` · `未归档`
  - 简介：Discover beautiful Lottie animations powered by Kotlin Multiplatform.
- **[TwooSix/Openlist-Ani](https://github.com/TwooSix/Openlist-Ani)** — 🧩 垂直小众活跃 (128⭐, 近6天活跃；需核实功能深度) · `Python` · Forks: 12 · 最近推送: `2026-11-22` · `未归档`
  - 简介：从RSS订阅源中自动获取番剧更新并通过OpenList离线下载至对应网盘
- **[ersh1/OpenAnimationReplacer](https://github.com/ersh1/OpenAnimationReplacer)** — 🧩 垂直小众活跃 (54⭐, 近89天活跃；需核实功能深度) · `C++` · Forks: 30 · 最近推送: `2026-08-31` · `未归档`
  - 简介：无描述
- **[guoqincode/Open-AnimateAnyone](https://github.com/guoqincode/Open-AnimateAnyone)** — ⚠️ 历史高热但超1年未更新 (2915⭐, 872天未推代码) · `Python` · Forks: 237 · 最近推送: `2024-07-09` · `未归档`
  - 简介：Unofficial Implementation of Animate Anyone
- **[tuanapi/OpenAnime-Linux](https://github.com/tuanapi/OpenAnime-Linux)** — ⚠️ 极冷门未验证 (17⭐, 近49天活跃；星数过低，警惕玩具项目或效果不佳) · `JavaScript` · Forks: 2 · 最近推送: `2026-10-11` · `未归档`
  - 简介：OpenAnime için WebGPU destekli gayriresmi Linux istemcisi
- **[DCCStudios/F4-OpenAnimationReplacer](https://github.com/DCCStudios/F4-OpenAnimationReplacer)** — ⚠️ 极冷门未验证 (17⭐, 近66天活跃；星数过低，警惕玩具项目或效果不佳) · `C++` · Forks: 3 · 最近推送: `2026-09-24` · `未归档`
  - 简介：A conversion of Open Animation Replacer for Fallout 4.
- **[AimesSoft/NipaPlay-OfficialWebUrl](https://github.com/AimesSoft/NipaPlay-OfficialWebUrl)** — ⚠️ 极冷门未验证 (2⭐, 近1天活跃；星数过低，警惕玩具项目或效果不佳) · `HTML` · Forks: 1 · 最近推送: `2026-11-27` · `未归档`
  - 简介：NipaPlay-Reload官方下载网站 nipaplay.aimes-soft.com的源代码
- **[AimesSoft/homebrew-nipaplay-reload](https://github.com/AimesSoft/homebrew-nipaplay-reload)** — ⚠️ 极冷门未验证 (0⭐, 近9天活跃；星数过低，警惕玩具项目或效果不佳) · `Ruby` · Forks: 1 · 最近推送: `2026-11-20` · `未归档`
  - 简介：nipaplay的homebrew tap仓库
- **[stan0312/NipaPlay-Mod](https://github.com/stan0312/NipaPlay-Mod)** — ⚠️ 极冷门未验证 (0⭐, 近18天活跃；星数过低，警惕玩具项目或效果不佳) · `Dart` · Forks: 0 · 最近推送: `2026-11-10` · `未归档`
  - 简介：NipaPlay-Reload modified: danmaku removed + swipe gesture to switch episodes
- **[TsangAsuna/nipaplay-spec](https://github.com/TsangAsuna/nipaplay-spec)** — ⚠️ 极冷门未验证 (0⭐, 近58天活跃；星数过低，警惕玩具项目或效果不佳) · `TypeScript` · Forks: 0 · 最近推送: `2026-10-01` · `未归档`
  - 简介：NipaPlay-Reload feature spec (verified against b098594d) + one-item-per-run spec workflow
- **[catprisbrey/Godot4-OpenAnimationLibraries](https://github.com/catprisbrey/Godot4-OpenAnimationLibraries)** — ❌ 冷门且长期停更 (346⭐, 498天未更新) · Forks: 51 · 最近推送: `2025-07-19` · `未归档`
  - 简介：Ready-to-use Animation libraries to retarget to bones in Godot4

## 二、高讨论度 GitHub Issues（真实踩坑与社区反馈）
- [sinangym/GoymenERP: EPIC: Göymen ERP end-to-end vertical-slice delivery](https://github.com/sinangym/GoymenERP/issues/66) (评论数: 2500, 状态: open)
- [nandhanda/heyyy: heyyy](https://github.com/nandhanda/heyyy/issues/1) (评论数: 2500, 状态: open)
- [Oteryn/Oteryn-Game: coord: deliver post-blocker gameplay vertical slice](https://github.com/Oteryn/Oteryn-Game/issues/162) (评论数: 2500, 状态: closed)
- [nandhanda/heyyy: Bubluu ](https://github.com/nandhanda/heyyy/issues/6) (评论数: 2500, 状态: open)
- [okou-ai/okou: Epic #38371 controller evidence continuation after #41678](https://github.com/okou-ai/okou/issues/41908) (评论数: 2500, 状态: closed)
- [mzhsy1/MzDKPlayer: V1.16.8 v7a 安卓6机顶盒安装失败](https://github.com/mzhsy1/MzDKPlayer/issues/12) (评论数: 85, 状态: closed)
- [AimesSoft/NipaPlay-Reload: [Bug] macos 使用erika播放器内核打开smb媒体库文件失败](https://github.com/AimesSoft/NipaPlay-Reload/issues/987) (评论数: 26, 状态: closed)
- [wang-bin/fvp: 播放h265的带内嵌字幕的视频有概率闪退。](https://github.com/wang-bin/fvp/issues/239) (评论数: 26, 状态: closed)
- [wang-bin/fvp: Linux设备播放视频颜色不正常。颜色几乎翻色了 但是很深黑红。](https://github.com/wang-bin/fvp/issues/258) (评论数: 22, 状态: open)
- [AimesSoft/NipaPlay-Reload: 关于ios 1.3.8版，播放本地视频、弹幕问题](https://github.com/AimesSoft/NipaPlay-Reload/issues/36) (评论数: 19, 状态: closed)

---

=== CHANNEL: agy (Google Antigravity Subscription (Google Search Grounding)) ===
# macOS (Apple Silicon) 原生动画播放器竞品与架构调研报告（Google 全网广度取证）

---

## 一、竞品全景与开源合规总表（Star / 活跃度 / License / 可借鉴性）

| 项目 / 产品 | 定位与技术栈 | GitHub Stars（约） | License | 代码借鉴合规评估 | 核心架构特征 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **[IINA](https://github.com/iina/iina)** | macOS 原生视频播放器（Swift + AppKit + `libmpv`） | ~47.4k | **GPL-3.0** | **强传染性**：若商业闭源或非 GPL 开源，不可直接复制代码；可借鉴其窗口/OSD/JS 插件 API 设计思想 | v1.4.0 引入基于 `JavaScriptCore` 的插件系统（`iina.core` / `iina.mpv` / `iina.event`） |
| **[Animeko](https://github.com/open-ani/animeko)** (原 Ani) | 跨平台追番与弹幕播放器（100% Kotlin / Compose Multiplatform） | ~22.2k | **AGPL-3.0** | **最严传染性**：严禁在闭源/非 AGPL 项目中直接复用代码；适合借鉴 Bangumi 映射与弹幕架构设计 | `mediamp` + `anitorrent` (BT 边下边播) + Bangumi 进度同步 + 弹弹play/云端弹幕过滤 |
| **[Swiftfin](https://github.com/jellyfin/Swiftfin)** | Jellyfin 官方 Apple 端客户端（Swift + SwiftUI，iOS/tvOS） | ~4.3k | **MPL-2.0** | **文件级弱传染**：修改原文件需开源，新增独立文件可闭源；**Apple 生态最适合参考/复用部分模块** | 双播放内核（默认 MPV 保 MKV 兼容 + 原生 AVPlayer） |
| **[Tsukimi](https://github.com/tsukinaha/tsukimi)** | Linux 第三方 Jellyfin/Emby 客户端（Rust + GTK4-rs + libadwaita + mpv） | ~3.1k | **GPL-3.0** | **强传染性**：不可直接复制代码至闭源项目；适合借鉴并发详情页加载与分块缓存设计 | `mpv` (`gpu-next`) 零拷贝渲染；轻量级本地元数据与 `image_tag` 缓存 |
| **[NipaPlay-Reload](https://github.com/AimesSoft/NipaPlay-Reload)** | 跨平台本地/Emby/Jellyfin 弹幕播放器（Flutter/Dart + Rust） | ~1.9k | **MIT** | **极度友好**：允许商用与闭源复用（保留版权声明即可），Rust 弹幕排版/相似度过滤逻辑可直接参考 | 挂载 Emby/Jellyfin 媒体库 + 高性能原生弹幕排版引擎 |
| **[yetone/magpie](https://github.com/yetone/magpie)** | 本地 AI 网关与菜单栏应用（Go + Web UI） | ~42.7k | **MIT** | **极度友好**：可直接借鉴其「本地 Daemon 网关 + GUI + CLI + AI Agent」统一协议与故障转移架构 | `127.0.0.1` 本地代理池化多模型/多订阅，统一调度 Claude Code / Codex / Gemini CLI |
| **[Infuse](https://firecore.com/infuse)** | Apple 全家桶商业播放器（macOS/iOS/tvOS） | 闭源商业 | 商业专有 | 仅参考 UX 与开源配套插件 [InfuseSync](https://github.com/firecore/InfuseSync) 思路 | 苹果生态画质天花板（杜比视界/HDR），支持「媒体库模式」本地缓存与「直连模式」 |
| **VidHub** | 跨平台网盘+媒体库聚合商业播放器（macOS/iOS/Android/TV） | 闭源商业 | 商业专有 | 仅参考聚合搜索与中文刮削 UX | 原生聚合多网盘（阿里/115）+ Emby/Plex，支持跨源全局聚合搜索 |
| **Hills** | 面向多服玩家的 Emby 客户端（主力 Windows / Android / TV） | 闭源商业 | 商业专有 | 仅参考多服线路切换、预加载与磁盘缓存交互 | 主打多服务器/多线路故障转移、STRM 直链、MPV/ExoPlayer 双核磁盘缓存 |
| **AfuseKt** | 异构源整合播放器（主力 Android / Android TV） | 闭源商业 | 商业专有 | 无 macOS 原生端；仅参考异构源（Emby/Alist/WebDAV）融合思路 | 强调多协议大杂烩整合，需注册账号体系 |

---

## 二、六大核心维度深度取证

### 1. 首屏结构（继续观看 / 最近添加 / 媒体库）
* **主流媒体库派（Infuse / Swiftfin / Tsukimi）**：采用经典的「顶栏/侧边栏导航 + 纵向多轨横向滚动（Rail）」结构。首屏第一轨固定为 **继续观看（Continue Watching / Next Up）**，强调“秒开续播”；其下为各媒体库入口与 **最近添加（Recently Added）**。
  * **Infuse** 凭借本地元数据库缓存，首屏冷启动即可立即渲染“继续观看”列表，无需等待服务器慢查询（详见 [Firecore 文档](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGOkOtrUNap99hi1tu7MBue0rbxsRMw_-ORbjF4Xac5ENR-ju4dV77cwTzv2I-N07EdbDrWSMcjWSDrKNX4SG8-7lHCPH2nLkS-WI_8nQtfp3FsR02yE3gla8jVGZ-0tVRUydsFj9ZGkPtNZdONQ8lOZm9CTM-HZy6MqLFnS8JE0OuAJ91wAUVQitt9L7_aImA9RWdeIJt0)）。
* **追番/动画特化派（Animeko / NipaPlay-Reload）**：首屏弱化传统“电影海报墙”，强化**追番表（放送日历/在看列表）**与**已看集数进度条**，将 Bangumi 收藏状态（在看/想看/看过）与本地/远端媒体源直接打通（参见 [Animeko GitHub](https://github.com/open-ani/animeko)）。
* **纯播放器派（IINA）**：无媒体库首屏，以极简启动面板 + 原生 macOS 窗口/OSD 为核心；其 [JavaScript 插件 API](https://docs.iina.io/)（`iina.core.osd(...)`、权限声明 `"show-osd"`）证明了「核心播放器轻量化 + 插件/脚本扩展侧边栏与 OSD」在 macOS 上的高接受度。

### 2. 番剧详情页选集动线与季切换
* **Emby/Jellyfin 传统动线（Swiftfin / Tsukimi）**：遵循 `Series（剧集） -> Season（季） -> Episode（集）` 三级层级。**Tsukimi** 在详情页做了**并发详情页加载与分集分块缓存（episode chunk caching）**，以缓解长篇番剧（如数百集）切换季时的 UI 卡顿（参见 [Tsukimi Releases](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFy9Y2H1wpUE3a0GJlthT5P1jAavViylxs4gM3ckFG3VP3f3Ag-eZ8QWRIJXZgTwEipBNZPVsDCCwB2CMCwH3XmDN7hjK70uohziW2BJyiF9axjKx6o40og6UXtax2UokeI3Brv8xwG9TkQaoRuS8aAccDG1xU7sF3EBxkWzg==)）。
* **动画特化动线（Animeko）**：动画常见痛点是 TMDB/Emby 的“按季拆分”与 Bangumi 的“独立条目（续作独立建条）”不一致，以及 SP/OVA/特典编号混乱。Animeko 通过将 **Bangumi 条目与单集精确映射**，在详情页直接平铺选集格子（带已看/未看/缓存状态标记），并联动弹幕源（弹弹play + 云端弹幕池）和播放源切换，大幅缩短选集动线（参见 [Animeko Bangumi 讨论](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQEMGI21BMFEPMdO3s2cs9Y1Vb1Ber3usRGuTuA1WaWeU6sS_GYUJVSFgLcIEeWKcSIUFqWCmQkOQ2M-3GlGpFCup2p8Qj-qQoOiPnta8qqzjZErzOxpdsOWJS6aSoI=)）。

### 3. 本地缓存机制与 Emby/Jellyfin API 性能优化
这是决定客户端能否“秒开”且不被公益服封禁的核心技术壁垒：
1. **Emby/Jellyfin `/Items` API 瘦身**：
   * **`Fields` 白名单**：只请求当前视图所需字段（如 `Path`、`Genres`、`Studios`、`MediaStreams`），严禁全量拉取导致服务端内存飙升与 JSON 膨胀。
   * **`EnableImages=false` 延迟加载**：在全库或增量元数据同步通道中关闭内联图片处理，封面图仅在视图进入可视区时按 `image_tag` 懒加载并落盘磁盘缓存（Tsukimi 即采用 `image_tag` 校验机制）。
   * **`ETag` 实体标签比对**：Emby/Jellyfin 每个 Item 均带 `ETag`（参见 [Jellyfin/Emby API 规范](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGwWpVVHo8z3OCsSjC2eVQfVzj0PSh_GF_znkj8ysfA51ygv1chErLNjswtUuSXgZyW0qJpUYGTIz8TlNpzbEwkmW6Pjd2aoI-_a_aqhbfOj3LgaBBlnKXm9R-MG8w1zeMQEx1bGk6Z)）。客户端在 SQLite 中以 `Id (GUID)` 为主键存储 `ETag` 与 `last_modified`：同步时先拉轻量级 `Id + ETag` 列表做本地 Diff——**仅拉取新增 ID、更新 ETag 变更项、清理服务端已删除 ID**，并用显式事务（`BEGIN TRANSACTION ... COMMIT`）批量写盘。
2. **服务端增量同步辅助（InfuseSync 模式）**：
   * 面对超大媒体库，纯客户端轮询 `/Items` 仍可能给服务端造成压力，这也是很多公益服禁用 Infuse「媒体库模式」的原因。Firecore 开源的 **[InfuseSync](https://github.com/firecore/InfuseSync)** 插件通过 Hook Emby/Jellyfin 服务端内部事件（增删改、观看状态变更）记录变更日志（Changelog），让客户端通过增量接口在秒级完成同步。
3. **播放流与离线缓存**：
   * **Hills** 内置 MPV 磁盘缓存与下一集预加载，显著降低切集等待。
   * **Animeko** 利用 KMP 共享层（常见 SQLDelight/SQLite 模式）管理离线缓存与 BT 分片缓存。

### 4. 多服务器切换与跨服搜索实现
* **单服独立派（Tsukimi / Swiftfin / Infuse 直连）**：界面围绕“当前选中的单个服务器”展开；虽然 Infuse 允许添加多个 Emby 源，但多服切换割裂，聚合检索弱。
* **多服独立 + 全局聚合搜索派（Hills / VidHub / AfuseKt）**：
  * **Hills**：公认的多服管理标杆，支持**多服务器、多线路故障转移、STRM 直链**，并提供**跨服一键全局聚合搜索**（参见社区对比 [NodeSeek / 评测汇总](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQG5bTj1MZL6wBvfjn24VMtoh7FUPpNKEkEBWyYkGXf8wXbwI8HoO9enDmWGBCpdyREA8lbU15YgwkVJgEMybs4_bci1U8AgTOv0LW0JtfE56MMg6L3H2cyTCHGUkQPjfygu-iOHBvpJTEBD1ZYlpfXaVIIRMdKzpo2j9SU=)）。
  * **VidHub**：支持 Emby/Plex 与阿里云盘/115 等异构源并存，原生支持跨源全局聚合搜索。
  * **技术实现启示**：对多服全局搜索，应采用「**本地 SQLite FTS5 秒搜（已缓存服）+ 并发异步请求各服 `/Items?SearchTerm=...&Recursive=true`（直连/未全量缓存服）**」的混合架构，并按服务器分组/去重展示结果，同时设置单服超时熔断，避免一个慢服拖垮全局搜索。

### 5. 用户真实口碑与痛点（V2EX / NodeSeek / 社区反馈）
综合中文与海外社区长期讨论（[V2EX/NodeSeek/小众软件汇总](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHIosUC2ogAKKW7eH4JatxnZkhjLGZwMkkeKsbuKU5tJ6GpInZNV1BYi4pL9dFgOYU6pEoGmokomUh6pNlxvjFBKptMvlBkdvWvYwEAbubgQ9anw7Q79vNixSE=)、[买断与订阅评测](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHW8IfV-CzyZJVa5aBGVg4HC0z_XgM8YQ4wweI3Fb7-S-ANxVfXf7CzVYNcsHHDwwBZ9utXMYguUDC948HL93OV-aQEeto9CpdEt_dReyWMesvCA4DSamIY)）：
* **Infuse 痛点**：① 订阅费贵（¥88/年，买断 ¥698）；② 多服/公益服体验割裂，且**部分公益服明确封禁/限制 Infuse 媒体库模式**（怕全库扫库压垮服）；③ 缺乏原生弹幕与 Bangumi 追番生态。
* **VidHub 痛点**：① 性价比高（约 ¥98 买断）且中文刮削强，但在 Emby 公益服圈子存在生态争议，**部分私服/公益服将其拉黑**（参见 [Appinn 讨论](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGXiDDh1IdwdQwViN7oNxbkkR3MeMzkmzKgQoPvuUPHRxI7PqxOiRfg-K5VjAIbw_CZM93FC7bVG2nCDv_-OKhgxj2A_y3O70FCwPW_NWpRibYhsKHvGN5Hbw==)）；② 偶发 Emby 观看进度同步回滚/不同步 Bug。
* **Hills 痛点**：Windows/Android 端口碑极佳，但**缺少高质量 macOS 原生桌面端**，Apple Silicon 桌面用户吃不到红利。
* **AfuseKt 痛点**：仅限 Android/TV 端，无 macOS 原生客户端；需强制绑定账号体系，多协议杂糅导致部分版本 Bug 较多。
* **macOS 动画播放器的市场真空**：Apple Silicon macOS 上目前**没有**一款同时满足「**macOS 原生 SwiftUI/AppKit 质感 + libmpv 顶级渲染 + 多 Emby/Jellyfin 友好低负载缓存 + 跨服聚合搜索 + Bangumi/弹幕追番工作流**」的产品——Infuse 无弹幕且多服弱，IINA 无媒体库，Hills/AfuseKt 无原生 macOS 端，Animeko 为跨平台 Compose 渲染而非原生 Cocoa/SwiftUI 体验。

### 6. `yetone/magpie` 对“Desktop GUI + CLI + AI Agent”统一设计的启发
* 实测核查显示，**[yetone/magpie](https://github.com/yetone/magpie)**（MIT, ~42.7k Stars）并非视频播放器，而是由 yetone 打造的**本地 AI 网关与菜单栏桌面应用**（Go 后端 + Web UI，监听 `127.0.0.1`），用于池化多订阅模型并统一路由给 Claude Code / Codex / Gemini CLI 等 Agent（参见 [Magpie 官网](https://magpieai.cc) / [Repowise 分析](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGXTFybf-tSlivrD4Xh6Z4e0EC53RSiVC5l_XXFTR7KP01nqL1J9op7A99gexZ3aGb_8U-sPFtNOZQkUSBQc_DYXAeH_ZhTX0-3QRSQcdIMlVeF7M7qfzW3BIBzVbU=)）。
* **对本项目的架构启示**：若计划让你的 macOS 动画播放器具备「GUI + CLI + AI Agent 自动化控制（如用自然语言搜番、切源、整理追番进度、触发弹幕匹配）」能力，可直接借鉴 Magpie 的**本地 Loopback RPC/HTTP 守护进程模式**——播放器核心状态（播放控制、多服索引、SQLite 缓存、Bangumi 映射）通过本地 `127.0.0.1` API / Unix Socket 暴露，macOS 原生 GUI、CLI 工具与 AI Agent（MCP Server）共享同一套协议契约，避免逻辑割裂。

---

## 三、主流成熟方案 vs 小众方案对比与潜在坑点

| 维度 | 主流成熟方案（Infuse / IINA / Swiftfin） | 小众/垂直方案（Hills / Animeko / Tsukimi / NipaPlay-Reload） |
| :--- | :--- | :--- |
| **优势** | 编解码与 HDR/杜比视界稳定性极高；Apple 原生窗口、触控板手势、硬件加速（VideoToolbox/Metal）体验无可挑剔；生态与文档完备 | 精准击中垂直痛点：多服聚合搜索、STRM/线路故障转移、弹幕渲染与过滤、Bangumi 追番同步、低成本买断或开源免费 |
| **劣势与潜在坑点** | 1. 闭源商业软件（Infuse）价格高且对 Emby 公益服不友好；<br>2. IINA（GPL）与 Swiftfin（MPL）均缺乏弹幕与中文动画元数据映射；<br>3. 难以自定义“AI Agent / CLI”扩展 | 1. **跨平台框架的 macOS 质感折损**（Flutter / Compose / GTK4 在 macOS 菜单栏、毛玻璃、原生滚动惯性上均弱于 Swift/AppKit）；<br>2. **公益服风控坑点**：高频全库拉取或异常 User-Agent 极易触发服主封禁（如 VidHub/Infuse 媒体库模式的前车之鉴）；<br>3. **License 雷区**：Animeko (AGPL) / IINA & Tsukimi (GPL) 不可直接抄代码进闭源项目 |

---

## 四、面向 macOS (Apple Silicon) 原生动画播放器的直接落地建议

1. **技术栈与合规**：采用 **Swift + SwiftUI/AppKit + `libmpv`（Metal/VideoToolbox 硬解）**；参考 **Swiftfin (MPL-2.0)** 的 Apple 端双核/API 封装，弹幕排版与相似度过滤可合法借鉴 **NipaPlay-Reload (MIT)** 的 Rust 引擎思路，避开 GPL/AGPL 代码直接拷贝。
2. **缓存与防封设计**：默认采用「**按需懒加载 + SQLite (GRDB/FTS5) 本地缓存 + `Fields` 白名单 + `EnableImages=false` + `ETag` 增量 Diff**」策略；对大库/公益服默认**禁用全库暴力扫描**，仅同步“继续观看 + 最近添加 + 浏览过的目录”，并支持可选对接服务端 InfuseSync 插件。
3. **差异化杀手锏**：补齐 macOS 生态空白——**多 Emby/Jellyfin 独立侧栏 + 跨服并发聚合搜索（带单服超时熔断）+ Bangumi 单集映射与弹幕叠加 + 本地 RPC/MCP 接口（借鉴 Magpie 的 GUI/CLI/Agent 统一架构）**。

---

=== CHANNEL: grok (xAI Grok Subscription (Server-side X Search + Web Search)) ===
我先从 X 上的一手讨论和公开项目资料同时取证，重点核对首屏、缓存、多服务器和真实口碑。

第一轮里 Magpie 和 Hills 的产品定位和题目假设不一致。下一轮改用更窄的关键词，核对真实讨论和实现细节。

口碑样本还偏薄。我再补一轮按产品名的 X 帖和社区实战链接，把缓存与多服务器实现钉死。

X 上这批播放器几乎没有成规模的实测讨论。能当生产口碑的是 Infuse（付费、Apple 全家桶）和 IINA（本地播放），多服务器与番剧详情要向 Hills、Animeko 的公开行为学，代码上只有 NipaPlay-Reload（MIT）和 Swiftfin（MPL-2.0）适合借鉴。

Hills 官方只有 Android / Windows，没有 iOS / macOS。yetone/magpie 是 AI 模型网关，不是播放器。AfuseKt 的 4.4k star 仓库只有 Release，没有源码。

## 口径：刷屏和真在用

| 对象 | X 上实际热度 | 判断 |
| --- | --- | --- |
| IINA | 反复出现在「Mac 开源工具 Top 10」清单帖，星数互相抄 | 清单是分发内容；真口碑在 V2EX 作者帖和 HN，本地播放默认项 |
| Infuse | 官号发版有互动；用户把它当成 Plex 替代的播放端 | 生产口碑最实。痛点在社区，不在 X |
| Animeko | 几乎只有一条实测吐槽 | 22k star 的热度在 GitHub / 中文社区，X 上没有讨论密度 |
| Swiftfin | 只有机器人介绍帖，0 赞 | X 无口碑。HN 承认能用、界面差一截 |
| VidHub / Hills / Afusekt / NipaPlay / Tsukimi | 产品名检索落到同名噪音或 0 条 | X 不能当口碑源。VidHub、Hills 的证据在 Reddit、Play、更新日志 |
| magpie | 出现在「中文开发者清单」里，讲的是模型路由 | 两个月冲到约 43k star、5000+ issue，是 AI 工具增长，和媒体库无关 |

## X 一手帖

实测或产品事实（按相关度）：

- 2026-11-29，[@CiUtsU](https://x.com/CiUtsU858/status/2126955723452203049)：Animeko 能 BT 追番，但功能和性能不如 qBittorrent / Motrix，优势只剩弹幕、超分、超帧。0 赞，是少数对着产品本身说话的帖。
- 2026-11-29，[@HardboyNever](https://x.com/HardboyNever/status/2127047157090058485)：生产组合是 MoviePilot + Emby + Infuse + Bark，NAS 搭好后自动追番。说明 Infuse 在中文 PT/NAS 流程里是播放终点。
- 2026-11-29，[@rwcshmr](https://x.com/rwcshmr/status/2126882198628266285)：Plex 按账号收费后改 Jellyfin，全设备用 Infuse，体验保持不变。
- 2026-11-23，[@infuse](https://x.com/infuse/status/2124912996527038771)：Infuse 8.5.11，弹幕字幕、Emby/Jellyfin/Plex 服务端生成的预览缩略图、iPhone Duo。90 赞、7105 浏览、12 条回复。同帖下 [@KevinJoel1974](https://x.com/KevinJoel1974/status/2124923690160951768) 问 Apple TV 上 Jellyfin 电影没声音。
- 2026-11-27，[@justcobuild](https://x.com/justcobuild/status/2126395938679947514) 与 [续帖](https://x.com/justcobuild/status/2126396123153916259)：Swiftfin 约 403 名贡献者，App Store，要常开 Jellyfin，tvOS 26+，1.7.1 于 2026-11-16。0 赞，是目录机器人。
- 2026-11-26，[@kristianfreeman](https://x.com/kristianfreeman/status/2125987290069540891)：出门两周 NAS 掉线，假期 Jellyfin 全员不可用。客户端缓存解决不了源站离线。
- 2026-08-27，[@luke_pighetti](https://x.com/luke_pighetti/status/2093046882469630160)：Jellyfin 无客户端也吃 12GB 内存。325 赞。大库慢是服务端问题，客户端要先画本地缓存。

清单和推销（不当实测）：

- 2026-11-29，[@fhwofjow51260](https://x.com/fhwofjow51260/status/2127017554136965428)、[@joyboy_sats](https://x.com/joyboy_sats/status/2127011513965978006)：IINA 被写成「免费、好看、格式全」。
- 2026-11-25，[@3changxin](https://x.com/3changxin/status/2125597778034495754)：按 11 月 8 日星数把 IINA 列为开源 Mac 应用第一（47.1k）。
- 2026-11-28，[@trystoicplayer](https://x.com/trystoicplayer/status/2126538047231787312)：Stoic 作者直接对标「用腻了 IINA/VLC」。
- 2026-11-28，[@AIMaxLab](https://x.com/AIMaxLab/status/2126813150628483077)：@yetone 的条目是「magpie 统一模型配置」，不是播放器。

Tsukimi、Hills、VidHub、NipaPlay、Afusekt 在本次 X 检索里没有可用的开发者实测帖。`Tsukimi` 命中的是同名画师和角色。

## 产品对照

星数和许可证取自 2026-11-29 前后的公开仓库页，会浮动。

| 产品 | 平台 | 星 / 许可证 | 首屏 | 选集与季 | 缓存 | 多服务器 | 能否借鉴代码 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| IINA | 仅 macOS，Swift + mpv | 47.4k，GPL-3.0；1.5.2 当天发布 | 无媒体库。播放窗口 + OSC + 播放列表 | 无 | 无元数据库 | 无。Emby 侧是外挂播放 | 播放壳、插件可学。GPL，闭源应用不能抄代码 |
| Animeko | Android / iOS / 桌面 JVM，KMP + Compose；桌面播放用 VLC | 22.2k，AGPL-3.0；约 11 月 23 日仍有推送 | 继续观看来自 Bangumi 收藏，加时间表、检索 | Bangumi `subjectId` + 条目内 `ep`；季名对不上 Jellyfin 时走 Series→Seasons→Episodes | 仓库层落库；BT 用 `torrent_cache` / `torrent_cache_episode` | 数据源聚合（BT、Emby、Jellyfin、自定义），不是多台家庭服务器并列 | AGPL，只读设计。改完若对外提供服务也要开源 |
| Hills | Android、Windows。Play 10k+ 下载，2026-10-29 更新 | 闭源 | 聚合视界：多台服务器入口放一起 | 下一集预加载；同一标题多版本片源 | 播放磁盘缓存；进度按服务器同步 | 聚合搜索、多线路、故障转移、播放中切线路。无限服务器在 Pro | 不能抄。交互最值得照着做 |
| Infuse | iOS / tvOS / Mac / Vision | 闭源，订阅 | 继续观看用横图顶栏；Next Up 单独一行，可钉选 | 跟服务器的季/集 | Direct：按需拉，占空间小，离线弱。Library：本地库，可合并来源，扫描更慢 | 多 share。Library 合成一个库；Direct 深链会跨源搜索 | 不能抄。首屏和缓存策略是标杆 |
| VidHub | iOS / tvOS / Mac | 闭源 | 海报墙；文件源和媒体服务器分开 | 片头片尾检测（2026-09 更新） | 用户抱怨过封面/缓存；作者把「服务器自带元数据、直连免刮削」当卖点 | NAS、SMB、WebDAV、网盘、Emby、Jellyfin、Plex 一处管理。2026-03 仍无 Emby Connect | 不能抄 |
| AfuseKt | Android 8+ | Release 仓 4.4k star，78 commits，无代码 | 资源库 + 顶部工具栏（日志描述） | 季封面切换、长按季 | 日志写过多服务本地缓存查询、详情轨道缓存、多版本请求减少到约 1/3 | 多线路、线路可隐藏、Plex 切用户 | 没有源码，不能借鉴 |
| NipaPlay-Reload | Win / macOS（Intel 与 Apple Silicon）/ Linux / Android / iOS，Flutter + Rust | 约 1.9k，MIT；1.11.12 于 2026-11-20 | 主界面、媒体库、库管理分开 | 新详情页接 TMDB logo、背景、剧照 | 本地进度与服务器进度合并，不覆盖更新的本地记录 | 挂载 Emby/Jellyfin | MIT，保留声明可改。UI 不是 AppKit |
| Tsukimi | Linux / Wayland，Rust + GTK4 + mpv | 3.1k，GPL-3.0；约 v26.11.1 | Emby/Jellyfin 浏览 | 常规剧集页 | JSON 文件缓存，四种策略；图片键 `{id}-{type}-{tag}` | 客户端实现以单连接为主，公开材料没有跨服搜索 | GPL。缓存策略值得抄思路 |
| Swiftfin | 仅 iOS / tvOS，SwiftUI | 4.3k，MPL-2.0；约 3649 commits | Continue Watching 被做成无标题大卡；tvOS 主屏不强制退出就不刷新 | 支持剧集库；Home Videos 一类库未完成 | 不把密码落盘，只存服务器发的 token | 按 ServerID 分账。同名用户在两台服务器是两个身份。没有跨服搜索 | MPL 最适合摘文件：改过的文件保持 MPL |
| magpie | macOS / Win / Linux 菜单栏 + CLI | 43.1k，MIT，Go；2026-09-23 创建 | 与媒体库无关 | — | — | 「多账号用尽再切下一个」是订阅池，不是媒体服务器 | 只借鉴「同一核心同时暴露 GUI 和 CLI」。播放器不要跟这个仓库 |

## 五个设计点

**首屏。** Infuse 把 Jellyfin 的 Continue Watching 和 Next Up 分开，继续观看是横图顶行，Next Up 要用户自己钉（[Firecore 帖](https://community.firecore.com/t/infuse-pms-and-jellyfin-continue-watching-only-for-pms/59923)）。Swiftfin 把顶栏做成放大的 header，用户觉得一屏只能看见一个半海报（[issue #1588](https://github.com/jellyfin/Swiftfin/issues/1588)）；tvOS 看完不回写主屏（[issue #1847](https://github.com/jellyfin/Swiftfin/issues/1847)）。Jellyfin `/UserItems/Resume` 在大库、有观看记录的用户上约 8 秒，没记录的用户约 0.35 秒（[jellyfin#17510](https://github.com/jellyfin/jellyfin/issues/17510)，2026-08）。首屏应先画上次的继续观看，再后台刷新。Hills 的「聚合视界」是多服务器版的同一想法。

**番剧详情。** Animeko 的条目和单集都是 Bangumi ID。`ep` 是条目内序号，不是系列 `sort`，也不是剧集 ID；分割放送的后半第一集可以是 `ep=1`、`sort=13`。对不上就回详情页（[uri-schemes.md](https://github.com/open-ani/animeko/blob/main/docs/uri-schemes.md)）。Jellyfin/Emby 的 Series 名经常不带「第二季」，扁平搜索会 0 命中；[PR #3190](https://github.com/open-ani/animeko/pull/3190) 改成先搜基础名，再 Series→Seasons→Episodes，并用季号只取该季。详情页应把季切换做成原地重绑选集，而不是返回重进。

**本地缓存。** Tsukimi 的策略最清楚：有缓存就用、强制刷新、绕过缓存、先读缓存再后台刷新；JSON 放缓存目录，图片用 id + 类型 + tag（[DeepWiki 结构说明](https://deepwiki.com/tsukinaha/tsukimi)）。Emby 官方图片文档：没有 tag 就不要去下；把 tag 放进 URL 会得到强缓存头；缓存键用主机名和端口之后的路径，内外网才能共用（[Images](https://dev.emby.media/doc/restapi/Images.html)）。Animeko 的 BT 缓存是两张表：合集一行、每集一行，删到没有集才删种子（[media-cache.md](https://github.com/open-ani/animeko/blob/main/docs/contributing/code/media/media-cache.md)）。Infuse 8.5.7 改善了 Emby/Jellyfin token 的跨启动缓存，也有人在 8.5.10 上报「缓存 token 失效后不会用保存的密码重新登录，VidHub 同账号正常」（[帖](https://community.firecore.com/t/emby-share-cannot-connect-after-app-relaunch-cached-token-not-recovered/61394)，2026-11-26）。集合 ETag 在移除条目时可能不变（[Emby 论坛，2022](https://emby.media/community/topic/107863-collection-etag-bug/)），不能当唯一增量信号。本次没有拿到客户端用 `Fields` / `EnableImages` 做前后对比的公开基准；Afusekt 3.0.3.3 日志写的是多版本详情少打 3 倍 API。稳妥做法是列表只取 Id、Name、Type、UserData、ImageTags、DateModified，图片另按 tag 请求。

**多服务器。** Swiftfin 用 ServerID 做凭证主键，只存 token，不存密码；两台机器上的同名用户必须各登一次（[issue #1839](https://github.com/jellyfin/Swiftfin/issues/1839)）。切换服务器时用户头像曾因为列表下标当 ID 而不更新，已由 [PR #1696](https://github.com/jellyfin/Swiftfin/pull/1696) 修掉。它是「切换当前服务器」，没有全局搜索。Hills 是全局搜索加每台服务器多条线路。Infuse Library 模式把多个源合成一个库，Direct 模式更新快、离线弱（[官方说明](https://support.firecore.com/hc/en-us/articles/360006462093-Streaming-from-Plex-Emby-and-Jellyfin)）。VidHub 把文件夹源和 Emby/Jellyfin/Plex 分开，避免对已有元数据再刮一遍（[r/emby](https://www.reddit.com/r/emby/comments/1fmi3v5/vidhub_app_for_apple_tv_4k_supports_dolby_vision/)）。

**窗口与插件（只学 IINA）。** 播放器是原生窗口：OSD、画中画、全屏、多屏 frame 都在 `core.window`；窗口没加载完时 OSD 会被忽略（[WindowAPI](https://docs.iina.io/interfaces/IINA.API.WindowAPI.html)）。插件 UI 是独立 WebView 进程，用 `postMessage` / `onMessage` 传 JSON，入口有 Overlay、Sidebar、独立窗口（[Web Views](https://docs.iina.io/pages/webviews.html)）。1.5.0 起侧边栏可固定，并解锁窗口长宽比（作者在 V2EX 的说明）。这解决的是播放壳，不解决媒体库。

## 口碑里的具体痛点

- HN：Infuse 是 Apple 上能播全编码、HDR/色彩和 Safari、QuickTime 一致的客户端；IINA 的 HDR 偏暗。Infuse 桌面端弹层会挡住主窗口，不像独立窗口。Swiftfin 能用，界面和完成度都差一截。有人嫌 Infuse 订阅贵，也有人说 Apple TV 上比 Plex 客户端稳。[讨论 1](https://news.ycombinator.com/item?id=45264415)、[讨论 2](https://news.ycombinator.com/item?id=47709653)、[讨论 3](https://news.ycombinator.com/item?id=49608207)。另有人因为 Infuse 下载和 4K 要付费、部分地区无法苹果支付，自己做了 macOS Jellyfin 客户端（[HN](https://news.ycombinator.com/item?id=47561733)）。
- V2EX：IINA 1.5.0 作者帖，9339 浏览（[t/1246346](https://www.v2ex.com/t/1246346)）。播放器横评里，Infuse 播放和杜比授权最强，操作转圈；VidHub 当时自称 2.0 播放器还没有缓存；几家都有缓存占带宽和发热（[t/1138751](https://www.v2ex.com/t/1138751)）。另一帖把「VidHub 不够好看、Infuse 刮削慢」当成自己做播放器的理由（[t/1146394](https://fast.v2ex.com/t/1146394)）。
- Reddit：VidHub 在 Apple TV 上把 Emby 的杜比视界做成了，买断价低于 Infuse；Emby Connect 仍要手填地址（[帖](https://www.reddit.com/r/VidHubvideoplayer/comments/1rx2qdz/emby_connect_support/)）。Trakt 不是实时（[介绍帖](https://old.reddit.com/r/VidHubvideoplayer/comments/1twii1m/what_is_vidhub.json)）。
- NipaPlay 1.11.12：Apple M5、160Hz 外接屏上，主窗口改为不透明合成后播放功耗约从 30W 降到 7W，并去掉启动闪黑。SMB 代理放到独立线程后，界面忙时不再卡播放。这是 Apple Silicon 上 Flutter 播放器的实测量，不是营销句。

## 建议落到这款原生播放器上的结构

1. 首屏三行：继续观看（本地先出）、接下来、最近添加。每条带来源服务器。季和库的筛选放第二层。
2. 番剧详情以 Bangumi 条目为身份，季是同一页里的切换，选集用条目内序号。播放源再映射到 Emby/Jellyfin 的 Series→Season→Episode。
3. 每个 ServerID 一个 SQLite。图片缓存键用「路径去掉主机 + image tag」。列表接口少要字段；Resume 不阻塞第一帧。token 失效要能用已存凭据重登。
4. 多服务器默认并列，全局搜索并发后用来源标记结果。线路故障转移和「换一台服务器」分成两个动作。
5. 播放窗口学 IINA：原生窗口、OSD、可固定侧栏。弹幕和进度合并可从 NipaPlay 的 MIT 代码改。Jellyfin 模型层可从 Swiftfin / jellyfin-sdk-swift 按文件摘，并保留 MPL。IINA、Tsukimi、Animeko 只读，不把代码编进闭源应用。

本次没有打开 App 做界面走查，Hills / VidHub / Afusekt 的交互来自官网、商店文案和更新日志。Emby `Fields` 与 `EnableImages` 没有公开的前后耗时数据。

---

=== CHANNEL: codex (OpenAI ChatGPT Personal Subscription (Server-side web_search)) ===
# macOS 原生动画播放器竞品取证笔记

**首版建议采用「按服务器浏览、全局搜索可选、首页先读本地快照」的架构。** 播放窗口参考 IINA，首页加载参考 Tsukimi 和 Infuse，番剧选集参考 Animeko，跨服交互参考 Hills。最关键的数据设计是把 **作品、剧集、可播放版本** 分开建模。两个服务器可以提供同一集，Bangumi 的一个条目也可能只对应服务端一季的后半段。续播必须能回到原来的服务器、账号与版本。 [IINA 架构](https://github.com/iina/iina/blob/develop/CONTRIBUTING.md) · [Tsukimi 首页源码](https://github.com/tsukinaha/tsukimi/blob/8ee6e272/src/ui/widgets/home.rs) · [Animeko 拆分季 PR](https://github.com/open-ani/animeko/pull/3560) · [Hills 官网](https://hills.im/zh-hans/)

取证日期为 **2026-11-29**。使用 6 组内置搜索请求，并打开官方文档、源码、PR、发布记录和技术实测核对。**【一手实证】**表示来源直接支持陈述，用户帖仅证明发帖者报告的体验。**【推断/待核实】**表示设计建议或仍有证据缺口。本次没有安装客户端或测量 Apple Silicon 冷启动。

## 1. 首屏、选集与多服务器

| 项目 | 【一手实证】可借鉴的结构 | 【推断/待核实】适用边界 |
|---|---|---|
| **IINA** `iina/iina` | 原生播放窗口可将标题栏、侧栏、OSC 停靠到不同位置。源码把窗口生命周期放在 `MainWindowController`，播放逻辑放在 `PlayerCore`。JS 插件 API 分别提供 OSD、视频上层 Overlay、侧栏、播放列表和事件。 | 适合作为播放器窗口、快捷键和扩展接口的样本。插件隐藏 OSC 后悬浮预览仍出现，维护者已合并修复，值得纳入窗口状态回归。 [界面发布记录](https://github.com/iina/iina/releases) · [架构](https://github.com/iina/iina/blob/develop/CONTRIBUTING.md) · [JS API](https://docs.iina.io/) · [Issue #6533](https://github.com/iina/iina/issues/6533) |
| **Animeko** `open-ani/animeko` | 以 Bangumi 条目、新番时间表、标签检索、打开即续看组织体验。看完自动同步追番进度，提供视频离线缓存，支持 Emby/Jellyfin 等视频源。Kotlin/Compose Multiplatform 将弹幕 UI、配置、API 与弹弹play 接入拆成模块。拆分季规则同时用于自动选源和手动选集预选。 | 是十款里最直接的番剧身份、集号和弹幕模块参考。桌面弹幕帧调度、密集场景帧率和媒体服务器跨服搜索范围待核。 [项目文档](https://github.com/open-ani/animeko) · [弹幕模块](https://github.com/open-ani/animeko/blob/main/danmaku/ui/build.gradle.kts) · [拆分季 PR](https://github.com/open-ani/animeko/pull/3560) |
| **Hills** | 官网列出 **Android 和 Windows**。明确提供跨已连接服务器聚合搜索、聚合视界、同片其他播放源，以及同一服务器的多线路切换。官方更新记录还列出启动直达媒体库、选集列表。 | 适合参考「当前服／全部服务器」和「换线路／换片源」的交互。查询扇出、排序、去重和元数据持久化待核。商店写明的磁盘缓存用于视频。 [官网](https://hills.im/zh-hans/) · [Google Play](https://play.google.com/store/apps/details?hl=en_US&id=com.mountains.hills) · [开发者更新记录](https://t.me/s/Hills_app/21) |
| **Infuse** | 官方发布记录可见 Up Next、最近添加、未观看、剧集详情季选择。Library Mode 合并多个来源、提供本地分类与较完整的离线浏览。Direct Mode 按需取服务端资料，体积较小、上新较快，历史版本也修过从续看入口进入时缺少季选择器的问题。 | 同时适合验证本地索引和直连两种模式。官方确认客户端缓存元数据与图片，数据库引擎、淘汰规则和续播首帧耗时待核。 [Firecore 模式说明](https://support.firecore.com/hc/en-us/articles/360006462093-Streaming-from-Plex-Emby-and-Jellyfin) · [版本记录](https://firecore.com/releases) |
| **VidHub** | Mac、iOS、Apple TV 支持 Emby/Jellyfin/Plex 直连，以及 SMB、WebDAV、网盘导入。官方教程分别展示服务器入口、媒体库分类排序和全局搜索。版本记录有后台刮削、海报加载优化和上一集／下一集控制。 | 可用于比较文件源与媒体服务器的入口组织。全局搜索是否覆盖所有直连服务器、季选择动线和元数据库结构待核。 [官方产品说明](https://vidhub.okaapps.com/what-does-vidhub-do/) · [接入指南](https://vidhub.okaapps.com/advanced-for-beginners/) · [App Store 版本记录](https://apps.apple.com/us/app/vidhub-video-library-player/id1659622164) |
| **AfuseKt** `AttemptD/AfuseKt-release` | Android 客户端支持 Emby/Jellyfin 直连、文件源刮削。3.4.3 记录了聚合历史小组件、详情布局调整、Plex 详情缓存优化。 | 聚合历史可作首页参考。Plex 缓存记录只覆盖该协议，Emby/Jellyfin 持久化与跨服搜索实现待核。发布仓库明确不含应用源码。 [发布仓库](https://github.com/AttemptD/AfuseKt-release) · [3.4.3](https://github.com/AttemptD/AfuseKt-release/releases/tag/Afusekt-3.4.3) |
| **NipaPlay-Reload** `AimesSoft/NipaPlay-Reload` | Flutter + Rust，有 Apple Silicon 构建。Classic 含番剧详情、流媒体详情和媒体库，提供弹弹play 自动匹配、Bangumi 进度同步和 Emby/Jellyfin 接入。Next 预览记录了继续观看、最近播放、自定义书架，作品页汇集剧集与播放来源。 | 和目标产品最接近的综合参考。**按版本核对 Classic 与 Next**，Next 发布记录曾改变 Emby/Jellyfin 接入范围。Classic 文档也列出混合库与文件夹型库的兼容限制。 [仓库及截图](https://github.com/AimesSoft/NipaPlay-Reload) · [服务器集成](https://github.com/AimesSoft/NipaPlay-Reload/blob/main/Documentation/server-integration.md) · [发行记录](https://github.com/AimesSoft/NipaPlay-Reload/releases) |
| **Tsukimi** `tsukinaha/tsukimi` | 当前上游定位是 **Linux Jellyfin 客户端**，用 GTK4-RS、mpv。可读的历史快照 `8ee6e272` 有继续观看、媒体库入口和逐库最近添加。多个账号写入设置，选中账号后初始化一个共享 API 客户端。 | 首页和缓存证据可精确追到历史提交。当前版的 Emby 兼容性及跨服聚合行为待核。 [当前仓库](https://github.com/tsukinaha/tsukimi) · [历史首页](https://github.com/tsukinaha/tsukimi/blob/8ee6e272/src/ui/widgets/home.rs) · [账号设置](https://github.com/tsukinaha/tsukimi/blob/8ee6e272/src/ui/models/settings.rs) · [客户端初始化](https://github.com/tsukinaha/tsukimi/blob/8ee6e272/src/client/emby_client.rs) |
| **Swiftfin** `jellyfin/Swiftfin` | Jellyfin 官方 iOS/tvOS Swift 客户端。已合并 PR 证实首页有 Next Up、可隐藏最近添加，并将首页重构为独立加载的 `ContentGroup`。有服务器选择菜单，tvOS 有季选择器。 | 适合参考 Swift 页面分组、选季和切服入口。公开证据未覆盖离线元数据库、跨服搜索和桌面窗口。 [官方仓库](https://github.com/jellyfin/Swiftfin) · [首页重构](https://github.com/jellyfin/Swiftfin/pull/2075) · [最近添加](https://github.com/jellyfin/Swiftfin/pull/1087) · [切服菜单](https://github.com/jellyfin/Swiftfin/pull/1267) · [季选择器](https://github.com/jellyfin/Swiftfin/pull/1446) |
| **magpie** `yetone/magpie` | 提供桌面窗口、菜单栏、TUI、CLI 和 Web UI，通过本地网关接入外部 Agent。GUI 有可搜索的配置选择器与 Profile，CLI 可直接调用工具。 | 可借鉴 GUI、CLI 与 Agent 共用服务接口的组织方式，用于搜索、打开作品和续播等动作。 [仓库与架构](https://github.com/yetone/magpie#how-it-fits-together) |

### 番剧详情页的关键路径

- **【一手实证】Emby 将季和剧集分成两个接口。** `GET /Shows/{Id}/Seasons` 取季，`GET /Shows/{Id}/Episodes` 支持 `SeasonId`、季编号和特别篇筛选。Animeko 则从条目关系接收 `splitSeason`，用 `sort`、`ep` 和季内序号匹配来源页。其 PR 对 1,134 条「线路 × 剧集」记录做回放，1,120 条可判定记录在修改后全匹配，14 条无法判定。作者按页面、线路和编号核对，未逐条核对视频内容。该 PR 也记录了条目关系新增 Room 数据库列。 [Emby 季接口](https://dev.emby.media/reference/RestAPI/TvShowsService/getShowsByIdSeasons.html) · [Emby 剧集接口](https://dev.emby.media/reference/RestAPI/TvShowsService/getShowsByIdEpisodes.html) · [Animeko 实测及迁移](https://github.com/open-ani/animeko/pull/3560)
- **【推断/待核实】续播卡直接打开上次那一集，海报卡打开作品详情。** 详情页将「继续第 N 集」设为主按钮，季选择器紧贴剧集列表，片源版本在集内切换。保存 Bangumi `subjectId` / `episodeId` 与服务端 `seriesId` / `seasonId` / `itemId` 的显式映射，并允许手动纠错。首批样本应覆盖分割放送、OVA、总集篇、0/11.5 集和一文件多集。AimesSoft 的单季 490 文件样本中，70 个文件在不同来源解释下可得多个有效 TMDB 身份，说明匹配歧义值得在详情页显式处理。 [Animeko 匹配规则](https://github.com/open-ani/animeko/pull/3560) · [AimesSoft 技术报告](https://aimes-soft.com/research/tr-2026-01/)

## 2. 缓存、增量同步与跨服查询

| 层 | 【一手实证】 | 【推断/待核实】适合首版的做法 |
|---|---|---|
| **首页快照** | Tsukimi 历史快照用 JSON 文件存首页数据，图片独立落盘，以服务器名称哈希划分目录。`ReadCacheAndRefresh` 命中时先返回缓存、后台更新文件。Infuse Library Mode 明确将资料和图片存在设备上。 | SQLite 保存媒体条目、首页各栏快照和待同步进度。首页先显示「继续观看、最近添加、媒体库」，每栏独立刷新。缓存命名空间使用服务器稳定标识和账号 ID。把「可立即显示续播卡」与「点击到有声首帧」作为两项指标。 [Tsukimi JSON 缓存](https://github.com/tsukinaha/tsukimi/blob/8ee6e272/src/utils.rs) · [目录源码](https://github.com/tsukinaha/tsukimi/blob/8ee6e272/src/ui/models/mod.rs#L224) · [图片加载](https://github.com/tsukinaha/tsukimi/blob/8ee6e272/src/ui/widgets/picture_loader.rs) · [Infuse](https://support.firecore.com/hc/en-us/articles/360006462093-Streaming-from-Plex-Emby-and-Jellyfin) |
| **Items 轻量查询** | Emby 列表返回精简 DTO，`Fields` 用于**追加**字段。`EnableImages` 控制响应里的图片信息，`EnableImageTypes` 与 `ImageTypeLimit` 可进一步收窄，另有 `SearchTerm`、`EnableUserData` 和分页参数。Jellyfin 客户端维护者实测，慢远端一个 1,334 部电影库的百条分页，从约 **8.0 秒降到 0.3 秒**，条件是明确电影类型与递归，或关闭用户数据。这个数字只覆盖其 Jellyfin 测试环境。 | 海报栏只取所用图片类型与尺寸，详情再补简介、版本和媒体轨道。纯索引页可关闭图片信息和用户数据，续播栏保留用户数据。Emby 与 Jellyfin 各自实测请求参数、响应字节和分页终止条件。 [Emby 字段说明](https://dev.emby.media/doc/restapi/Browsing-the-Library.html#fields) · [Items 参数](https://dev.emby.media/reference/RestAPI/ItemsService/getItems.html) · [Jellyfin API 实测](https://github.com/jellyfin/jellyfin-mpv-shim/blob/master/docs/jellyfin-api-notes.md) |
| **图片与 ETag** | Emby 官方建议把 DTO 的图片 tag 带回图片 URL，以获得强缓存响应头。图片变化时产生新 tag。HTTP `ETag` 与 `If-None-Match` 则用于对同一表示做条件请求，匹配时 GET 可返回 `304`。 | 图片缓存键用服务器身份、条目、图片类型、索引、tag 和尺寸档。同一服务器的内外网线路可共享。逐端点验证 HTTP 响应头再启用条件请求。DTO 的 `Etag` 字段应单独验证，尤其是 `/Items` 列表响应。 [Emby 图片缓存](https://dev.emby.media/doc/restapi/Images.html) · [Emby DTO](https://dev.emby.media/reference/RestAPI/ItemsService/getItems.html) · [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110.html#section-13.1.2) |
| **增量与离线** | Firecore 的 `firecore/InfuseSync` 服务端插件跟踪媒体变化，为 Library Mode 缩短同步时间。NipaPlay 的性能 PR 记录了远端大列表分批请求、逐页解析和有界缓存。其 1.11.12 还修复服务器重装、原 URL 不变但服务端 ID 改变时的重连。 | 有变更源时应用增量并处理删除。直连时先刷新首页小列表，后台分页校对。离线浏览、视频下载、观看进度待提交分别持久化。连接恢复时先处理待提交进度，再合并远端状态。重装同地址要经认证并验证身份映射。 [Firecore 插件](https://github.com/firecore/InfuseSync) · [性能 PR #1004](https://github.com/AimesSoft/NipaPlay-Reload/pull/1004) · [重连 PR #999](https://github.com/AimesSoft/NipaPlay-Reload/pull/999) |
| **跨服搜索** | Hills 明确支持跨已连接服务器搜索，Infuse Library Mode 明确支持合并来源，Tsukimi 和 Swiftfin 有单服选择或切换的实证。Hills 的搜索执行策略和 VidHub 的直连搜索覆盖度仍待核。 | 搜索先查已缓存索引，再对启用的服务器限并发查询，逐批展示结果并标注来源。切服或改关键词时取消旧请求。外部作品 ID 用于聚合同片展示，播放与进度仍绑定各自账号和条目。中文短标题、日文别名和罗马音需要单独验证召回率。 [Hills 聚合搜索](https://hills.im/zh-hans/) · [Infuse 模式](https://support.firecore.com/hc/en-us/articles/360006462093-Streaming-from-Plex-Emby-and-Jellyfin) · [Swiftfin 切服](https://github.com/jellyfin/Swiftfin/pull/1267) · [SQLite FTS5](https://www.sqlite.org/fts5.html) |

## 3. 用户口碑与可复现的坑

- **【一手实证｜Reddit、Firecore 社区】** 有 Infuse 用户报告 Jellyfin 升级后，连续播放看完却只同步了部分进度。另一位用户报告两种模式都跳过插在两季之间的特别篇。Firecore 团队在 Reddit 承认离线观看历史回传仍有改进空间。对应验收场景是断网看完、恢复连接、连续自动换集和特别篇插播。 [进度报告](https://www.reddit.com/r/jellyfin/comments/1quz6jo/progress_sync_issues_since_upgrade_to_1011x/) · [特别篇顺序](https://www.reddit.com/r/infusevideoplayer/comments/1wok0su/jellyfin_specials_watch_order/) · [Firecore 回复](https://www.reddit.com/r/infusevideoplayer/comments/1uj0wmn/hello_from_the_firecore_team/)
- **【一手实证｜V2EX、HN】** V2EX 有用户偏好电影与剧集分入口及完整筛选，也有 Infuse + Emby 转圈、VidHub + Jellyfin 卡顿的个案。HN 有用户称赞 IINA 的 macOS 体验，也有人提及用插件接 Jellyfin。对照测试应记录客户端版本、播放协议、编码和字幕类型。 [V2EX 客户端讨论](https://global.v2ex.com/t/1138751) · [VidHub 播放反馈](https://fast.v2ex.com/t/1047675) · [HN IINA 讨论](https://news.ycombinator.com/item?id=49940736)
- **【一手实证｜开发者复现】** NipaPlay 的 macOS DFM+ 曾因主线程等待弹幕字形生成而卡死，声音继续、UI 不响应。修复把生成操作移到渲染队列。发布记录称连续 642 次操作，最慢 78 ms。这里的指标是操作返回时间，适合指导弹幕压力测试。 [修复 PR #1011](https://github.com/AimesSoft/NipaPlay-Reload/pull/1011) · [含实测的版本记录](https://github.com/AimesSoft/NipaPlay-Reload/releases)
- **【推断/待核实｜X】** 本轮没有取得可打开、可归因的 X 用户原帖，X 口碑仍是证据缺口。 [尝试核验的 IINA 账号页](https://x.com/iina_app)

## 4. 活跃度与代码复用

**【一手实证】** Star 为 GitHub 检索快照。活跃度以抓取到的最新发行或官方更新为依据。

| 项目 | Star / 最近可见发行 | 许可证与复用范围 |
|---|---|---|
| IINA | 约 **47.4k** / **1.5.2** | GPL-3.0。窗口组织和插件接口适合参考，复制实现须满足 GPL 分发条件。 [仓库](https://github.com/iina/iina) · [许可](https://github.com/iina/iina/blob/develop/LICENSE) · [发行](https://github.com/iina/iina/releases/tag/v1.5.2) |
| Animeko | 约 **22.2k** / **6.4.1** | AGPL-3.0。重点参考剧集映射、同步和弹幕组织。采用源码时核查分发及适用的网络源码提供义务。 [仓库与许可](https://github.com/open-ani/animeko) · [发行](https://github.com/open-ani/animeko/releases/tag/v6.4.1) |
| Tsukimi | 约 **3.1k** / **26.11.1** | GPL-3.0 系列。以缓存策略、账号模型和 API 分层作为设计参考。 [仓库与许可](https://github.com/tsukinaha/tsukimi#license) · [发行](https://github.com/tsukinaha/tsukimi/releases/tag/v26.11.1) |
| Swiftfin | 约 **4.3k** / **1.7.1** | MPL-2.0，按文件适用。分发时按许可提供受覆盖文件的源码，适合评估单独复用 Swift 文件。 [仓库](https://github.com/jellyfin/Swiftfin) · [Mozilla MPL FAQ](https://www.mozilla.org/en-US/MPL/2.0/FAQ/) · [发行](https://github.com/jellyfin/Swiftfin/releases/tag/1.7.1) |
| NipaPlay-Reload | **1,892** / **1.11.12** | MIT。可优先评估复用媒体适配和数据模型，保留许可声明并逐项核对第三方依赖。 [仓库与许可](https://github.com/AimesSoft/NipaPlay-Reload) · [发行](https://github.com/AimesSoft/NipaPlay-Reload/releases/tag/v1.11.12) |
| magpie | **43,082** / **0.1.5092** | MIT。可评估复用 GUI、CLI、Agent 共用接口的实现。 [GitHub API 快照](https://api.github.com/repos/yetone/magpie) · [仓库与许可](https://github.com/yetone/magpie) · [发行](https://github.com/yetone/magpie/releases/tag/v0.1.5092) |
| AfuseKt | 约 **4.4k** / **3.4.3** | APK 发布仓库，应用源码复用无公开依据。 [仓库](https://github.com/AttemptD/AfuseKt-release) · [发行](https://github.com/AttemptD/AfuseKt-release/releases/tag/Afusekt-3.4.3) |
| Hills / Infuse / VidHub | 客户端 Star 无可比数据。官网可见 Hills Android **1.10.1**、Windows **1.5.5**，Infuse **8.5.11**，VidHub **3.1.2**。 | 本轮未找到可复用的客户端源码许可。InfuseSync 服务端插件单独以 GPL-3.0 发布。 [Hills 下载](https://hills.im/zh-hant/) · [Infuse 发行](https://firecore.com/releases) · [InfuseSync 许可](https://github.com/firecore/InfuseSync) · [VidHub 发行](https://apps.apple.com/us/app/vidhub-video-library-player/id1659622164) |

**【推断/待核实】首轮原型最值得测三条路径**。断网冷启时首页能否立即展示上次观看；从跨服搜索结果进入拆分季时能否选中正确一集并保留片源；离线看完后恢复连接时能否同步进度、避免旧值覆盖。三项分别记录首页可交互时间、点播到有声首帧时间、恢复连接到进度一致的时间。现有公开证据足以选择架构，**Infuse 的数据库引擎、Hills 的搜索算法及各产品在同一台 Apple Silicon 上的速度排名仍待验证**。 [Infuse 缓存说明](https://support.firecore.com/hc/en-us/articles/360006462093-Streaming-from-Plex-Emby-and-Jellyfin) · [Animeko 匹配验证](https://github.com/open-ani/animeko/pull/3560) · [NipaPlay 进度同步修复](https://github.com/AimesSoft/NipaPlay-Reload/releases/tag/v1.11.12)

---

=== CHANNEL: github_audit (GitHub API Second-Pass Repo Verifier) ===
## 二阶段核验：各路提及 GitHub 仓库的真实热度与维护状态
- **[sdan/openanimator](https://github.com/sdan/openanimator)** — ❌ 冷门且长期停更 (13⭐, 941天未更新) · 最近推送: `2024-05-01` · `未归档` · Issues: 0 · 简介：Create beautiful mathematical animations with text
- **[impel-intelligence/Minna](https://github.com/impel-intelligence/Minna)** — 🌱 近期高潜新秀 (21⭐, 日均+0.12⭐, 近60天活跃) · 最近推送: `2026-09-29` · `未归档` · Issues: 0 · 简介：A local-first search index and assistant for your Mac.
- **[jellyfin/Swiftfin](https://github.com/jellyfin/Swiftfin)** — 🔥 主流高热验证 (4310⭐, 近1天活跃) · 最近推送: `2026-11-28` · `未归档` · Issues: 68 · 简介：Native Jellyfin Client for iOS and tvOS 
- **[firecore/InfuseSync](https://github.com/firecore/InfuseSync)** — ✅ 成熟活跃方案 (155⭐, 近33天活跃) · 最近推送: `2026-10-26` · `未归档` · Issues: 13 · 简介：InfuseSync is a plugin for Emby and Jellyfin media servers that tracks all media changes to decrease sync times with Infuse clients.
- **[jellyfin-archive/Emby](https://github.com/jellyfin-archive/Emby)** — 🕰️ 已归档停更 (0⭐) · 最近推送: `2018-09-22` · `已归档` · Issues: 0 · 简介：Archive of MediaBrowser/Emby as of 2018-12-29
