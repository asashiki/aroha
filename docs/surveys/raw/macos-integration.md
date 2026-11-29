# 大调查（Deep Survey）聚合调研报告

- **调研主题**：macOS 原生视频播放器集成 libmpv 的技术方案调研(2025-2026)：1) libmpv render API (render.h) 是否支持 Metal/Vulkan；mpv 0.41/0.42 vo=gpu-next 在 macOS 的 macvk(MoltenVK) 上下文、wid 嵌入 NSView 的可行性；IINA 的 libmpv OpenGL 渲染方式与 IINA 对 gpu-next 的支持进展；SwiftUI+AppKit 嵌入 mpv 的开源实现(如 mpv-player cocoa-cb、MPVKit、libmpv-swift、Outplayer、Infuse 内核)；2) mpv ao=avfoundation vs ao=coreaudio 暂停时 CPU 占用问题、相关 issue；3) GPU 文字纹理缓存弹幕渲染实现(Metal/CoreText 图集、DanmakuKit、弹弹play 开放平台 API 与匹配接口)；4) 番剧跨站 ID 映射离线表：Fribb/anime-lists、anime-offline-database (manami-project)、Kometa Anime-IDs、anibridge-mappings、bangumi-data、Bangumi Archive 数据导出、TMDB/TVDB/AniDB -> Bangumi subject 映射覆盖率，以及 anitopy/aniparse 文件名解析；5) kitsunekko.net 日语字幕站的目录结构、抓取可行性/robots/现状、替代源(Jimaku.cc API)、字幕时间轴自动对齐工具(alass、ffsubsync)；6) Bangumi API v0 收藏/单集进度更新接口与 OAuth。
- **档位模式**：`deep` · **生成时间**：2026-11-29 23:00:05
- **本地完整归档目录**：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-macos-libmpv-2025-2026-1-7bbd74`

## 通道执行与容错状态
- ✅ **hn** (Hacker News Algolia Official Index (Points + Comments Calibration)) — 成功，耗时 7.58s（HN 帖子 13 条 / 评论 8 条） · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-macos-libmpv-2025-2026-1-7bbd74/channels/hn.md`
- ✅ **github** (GitHub Official Search & REST API (gh CLI)) — 成功，耗时 17.79s（仓库 26 个 / Issue 10 条） · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-macos-libmpv-2025-2026-1-7bbd74/channels/github.md`
- ✅ **agy** (Google Antigravity Subscription (Google Search Grounding)) — 成功，耗时 100.0s · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-macos-libmpv-2025-2026-1-7bbd74/channels/agy.md`
- ⚠️ **grok** (xAI Grok Subscription (Server-side X Search + Web Search)) — `timeout`：Grok 检索超时 (210s)
- ✅ **codex** (OpenAI ChatGPT Personal Subscription (Server-side web_search)) — 成功，耗时 458.79s（原生搜索 24 次） · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-macos-libmpv-2025-2026-1-7bbd74/channels/codex.md`
- ✅ **github_audit** (GitHub API Second-Pass Repo Verifier) — 成功，耗时 10.24s · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-macos-libmpv-2025-2026-1-7bbd74/channels/github_audit.md`

---

## 各存活通道原始取证汇总（离线兜底拼接）

=== CHANNEL: hn (Hacker News Algolia Official Index (Points + Comments Calibration)) ===
# Hacker News 官方索引与社区热度校准
- 检索词组：`gpu-next`, `mpv-player`, `macOS libmpv libmpv render`
- 命中帖子：13 条；一线工程师评论摘录：8 条

## 一、HN 帖子与热度分级
- **[Show HN: Manabi Reader – Learn Japanese by Reading on iOS and macOS (SwiftUI)](https://news.ycombinator.com/item?id=36674259)** — ✅ 社区有效讨论 (105 pts · 57 评论) · 日期: `2023-07-10` · [原文链接](https://reader.manabi.io/#page-top)
- **[Command Line Video Player](https://news.ycombinator.com/item?id=29867547)** — ✅ 社区有效讨论 (93 pts · 34 评论) · 日期: `2022-01-09` · [原文链接](https://github.com/mpv-player/mpv)
- **[Stream_libarchive: workaround various types of locale braindeath](https://news.ycombinator.com/item?id=15681351)** — 🧩 小范围讨论 (26 pts · 5 评论) · 日期: `2017-11-12` · [原文链接](https://github.com/mpv-player/mpv/commit/1e70e82baa9193f6f027338b0fab0f5078971fbe)
- **[mpv 0.30.0 released](https://news.ycombinator.com/item?id=21355852)** — ⚠️ 极低热度 (7 pts · 0 评论；缺乏社区验证) · 日期: `2019-10-25` · [原文链接](https://github.com/mpv-player/mpv/releases/tag/v0.30.0)
- **[Inbuilt Python Scripting Support in Mpv](https://news.ycombinator.com/item?id=35528243)** — ⚠️ 极低热度 (5 pts · 0 评论；缺乏社区验证) · 日期: `2023-04-11` · [原文链接](https://github.com/mpv-player/mpv/pull/11574)
- **[Apple is building its own GPU for the next iPhone](https://news.ycombinator.com/item?id=14023193)** — ⚠️ 极低热度 (2 pts · 1 评论；缺乏社区验证) · 日期: `2017-04-03` · [原文链接](http://www.theboxinternet.com/apple-building-gpu-next-iphone/)
- **[Command: Plug another slop faucet · mpv-player/mpv a3d4b59](https://news.ycombinator.com/item?id=48912891)** — ⚠️ 极低热度 (4 pts · 0 评论；缺乏社区验证) · 日期: `2026-07-14` · [原文链接](https://github.com/mpv-player/mpv/commit/a3d4b5919771a0ae351b80eb266c79681ee529b2)
- **[Vulkan Video Decoding: Usage Guide and FAQ](https://news.ycombinator.com/item?id=36769732)** — ⚠️ 极低热度 (4 pts · 0 评论；缺乏社区验证) · 日期: `2023-07-18` · [原文链接](https://github.com/mpv-player/mpv/issues/11739)
- **[Mpv now supports Vulkan Video Decoding](https://news.ycombinator.com/item?id=36135390)** — ⚠️ 极低热度 (4 pts · 0 评论；缺乏社区验证) · 日期: `2023-05-31` · [原文链接](https://github.com/mpv-player/mpv/issues/11739)
- **[Intel Scraps Rialto Bridge GPU, Next Server GPU Will Be Falcon Shores in 2025](https://news.ycombinator.com/item?id=35047916)** — ⚠️ 极低热度 (2 pts · 0 评论；缺乏社区验证) · 日期: `2023-03-06` · [原文链接](https://www.anandtech.com/show/18756/intel-scraps-rialto-bridge-gpu-next-server-gpu-will-be-falcon-shores-in-2025)
- **[Intel Scraps Rialto Bridge GPU, Next Server GPU Will Be Falcon Shores in 2025](https://news.ycombinator.com/item?id=35024834)** — ⚠️ 极低热度 (2 pts · 0 评论；缺乏社区验证) · 日期: `2023-03-04` · [原文链接](https://www.anandtech.com/show/18756/intel-scraps-rialto-bridge-gpu-next-server-gpu-will-be-falcon-shores-in-2025)
- **[Intel Scraps Rialto Bridge GPU, Next Server GPU Will Be Falcon Shores in 2025](https://news.ycombinator.com/item?id=35075607)** — ⚠️ 极低热度 (1 pts · 0 评论；缺乏社区验证) · 日期: `2023-03-08` · [原文链接](https://www.anandtech.com/show/18756/intel-scraps-rialto-bridge-gpu-next-server-gpu-will-be-falcon-shores-in-2025)

## 二、HN 评论区实战反馈摘录
- **@verdverm** (`2026-11-22`, 讨论串《Jensen Huang's fall is bad news for Silicon Valley's accelerationists》, [链接](https://news.ycombinator.com/item?id=50596468))：> looking forward to having him lead the first post-AI wave of gaming GPUs next year Seems far fetched that there will be any production room for gaming GPUs. Jensen was already signaling nvidia would not be doing those because data center GPUs are too profitable.
- **@SpicyLemonZest** (`2026-11-21`, 讨论串《Jensen Huang's fall is bad news for Silicon Valley's accelerationists》, [链接](https://news.ycombinator.com/item?id=50592773))：He seemed like a cool guy. I was looking forward to having him lead the first post-AI wave of gaming GPUs next year, I was devastated the day the news broke, and to be honest I'm still holding out hope for a good redemption arc. When it comes to non-billionaires supporting him, I don't think the story is any more compl
- **@bix6** (`2026-11-10`, 讨论串《CoreWeave bond yield tops 16% as AI credit stress rises》, [链接](https://news.ycombinator.com/item?id=50435924))：So there’s a chance I can pickup some discounted GPUs next year?
- **@esseph** (`2026-11-04`, 讨论串《AMD expects to outsell Intel in Q4 for the first time in history》, [链接](https://news.ycombinator.com/item?id=50368864))：> Optane Optane really died before LLMs went big. I was at an enterprise using a TON of them, often for SAP HANA workloads. > AMD have... turned out some decent gaming graphics cards and fine server CPUs but little else. I'm on a AMD desktop, using an AMD gpu, next to a gaming console using an AMD CPU and GPU, making l
- **@cookiecaper** (`2015-07-25`, 讨论串《Why Debian returned to FFmpeg》, [链接](https://news.ycombinator.com/item?id=9948501))：https://github.com/mpv-player/mpv/wiki/FFmpeg-versus-Libav gives an interesting perspective. Libav sounds like it's strict about good software practices and merciless in its exclusion and deletion of "bad" code. This may make a cleaner, more sustainable product over the long term, but it makes compatibility a nightmare
- **@dangerlibrary** (`2015-03-16`, 讨论串《High quality GIF with FFmpeg》, [链接](https://news.ycombinator.com/item?id=9213280))：ffmpeg is downright magical - just don't get caught using the one in the Ubuntu/Debian repositories. Compile your own ffmpeg if you have any need to do serious work; the Libav fork just isn't as capable. The reasons are obvious if you look into the development philosophies of the two projects. https://github.com/mpv-pl
- **@yorhel** (`2014-11-23`, 讨论串《Youtube-dl》, [链接](https://news.ycombinator.com/item?id=8648162))：Note that quvi support has been removed on mpv git recently. They seem to be considering a switch to youtube-dl instead. https://github.com/mpv-player/mpv/commit/9b45b48c466765b6491...
- **@gioele** (`2014-07-29`, 讨论串《Reintroducing FFmpeg to Debian》, [链接](https://news.ycombinator.com/item?id=8100944))：I think the FFmpeg vs libav debate is succinctly described by this quote from https://github.com/mpv-player/mpv/wiki/FFmpeg-versus-Libav > Although we don't agree with everything FFmpeg does, and we like some of Libav's general goals and development directions, FFmpeg is just better from a practical point of view. > It

---

=== CHANNEL: github (GitHub Official Search & REST API (gh CLI)) ===
# GitHub 官方索引与热度校准报告
- 检索词组：`gpu-next`, `mpv-player`, `macOS libmpv libmpv render`
- 命中去重仓库数：26；高讨论度 Issues 数：10

## 一、仓库热度与维护健康度分级（客观 API 指标）
- **[Fribb/anime-lists](https://github.com/Fribb/anime-lists)** — ✅ 成熟活跃方案 (282⭐, 近4天活跃) · Forks: 26 · 最近推送: `2026-11-24` · `未归档`
  - 简介：Anime-Mapping Project
- **[hooke007/mpv_PlayKit](https://github.com/hooke007/mpv_PlayKit)** — 🔥 主流高热验证 (7861⭐, 近9天活跃) · `GLSL` · Forks: 239 · 最近推送: `2026-11-19` · `未归档`
  - 简介：🔄 mpv player 播放器折腾记录 Windows conf | 中文注释配置 汉化文档 快速帮助入门 | mpv-lazy 懒人包 Win11 x64 config | 着色器 shader 滤镜 filter 整合方案
- **[mpvnet-player/mpv.net](https://github.com/mpvnet-player/mpv.net)** — 🔥 主流高热验证 (5591⭐, 近293天活跃) · `C#` · Forks: 228 · 最近推送: `2026-02-09` · `未归档`
  - 简介：🎞 mpv.net is a media player for Windows with a modern GUI.
- **[mpv-android/mpv-android](https://github.com/mpv-android/mpv-android)** — 🔥 主流高热验证 (3741⭐, 近4天活跃) · `Kotlin` · Forks: 560 · 最近推送: `2026-11-24` · `未归档`
  - 简介：Video player for Android based on libmpv ↦ #mpv-android @ irc.libera.chat
- **[tomasklaen/uosc](https://github.com/tomasklaen/uosc)** — 🔥 主流高热验证 (3538⭐, 近1天活跃) · `Lua` · Forks: 121 · 最近推送: `2026-11-27` · `未归档`
  - 简介：Feature-rich minimalist proximity-based UI for MPV player.
- **[marlboro-advance/mpvEx](https://github.com/marlboro-advance/mpvEx)** — 🔥 主流高热验证 (2832⭐, 近36天活跃) · `Kotlin` · Forks: 257 · 最近推送: `2026-10-24` · `未归档`
  - 简介：A beautiful media player for android, based on mpv-android and built with Jetpack Compose. Forked from mpvKt
- **[stax76/awesome-mpv](https://github.com/stax76/awesome-mpv)** — 🔥 主流高热验证 (2330⭐, 近298天活跃) · Forks: 66 · 最近推送: `2026-02-04` · `未归档`
  - 简介：A curated list of awesome mpv resources.
- **[422658476/MPV-EASY-Player](https://github.com/422658476/MPV-EASY-Player)** — ✅ 成熟活跃方案 (1459⭐, 今日活跃) · `Lua` · Forks: 65 · 最近推送: `2026-11-29` · `未归档`
  - 简介：MPV-EASY Player - An easy to use, modern video player based on mpv （一个基于MPV,易于使用,现代化的视频播放器）
- **[Zfinix/eleven](https://github.com/Zfinix/eleven)** — ✅ 成熟活跃方案 (1042⭐, 近4天活跃) · `TypeScript` · Forks: 159 · 最近推送: `2026-11-24` · `未归档`
  - 简介：Agent-first reverse engineering for macOS, Windows and Linux: any ACP agent reads, renames and patches binaries, Android apps and GPU kernels next to you.
- **[prabanta-dev/janas](https://github.com/prabanta-dev/janas)** — ✅ 成熟活跃方案 (755⭐, 近1天活跃) · `C` · Forks: 78 · 最近推送: `2026-11-28` · `未归档`
  - 简介：37 tok/s from Qwen3-Next-80B (48 GB) on a 32 GB laptop, 24 without drafts vs 2.8 for llama.cpp; reading 62 vs 16 tok/s. Faster than llama.cpp on all 13 models compared in Q4_K_M. LLMs bigger than your RAM, pure C, CPU or
- **[Wallawalla47/Infernix](https://github.com/Wallawalla47/Infernix)** — ✅ 成熟活跃方案 (331⭐, 今日活跃) · `C++` · Forks: 43 · 最近推送: `2026-11-29` · `未归档`
  - 简介：C++/CUDA single-GPU inference engine for Qwen3.8 (incl. Qwen3.8-Flash-Next with offloaded experts) on the RTX 5090; grew from NInfer
- **[Tigerest/Tigerest-Theater](https://github.com/Tigerest/Tigerest-Theater)** — ✅ 成熟活跃方案 (304⭐, 近5天活跃) · `GLSL` · Forks: 14 · 最近推送: `2026-11-24` · `未归档`
  - 简介：Cross-platform Emby desktop client with embedded mpv, GPU-Next, UOSC, danmaku and configurable shader profiles.
- **[KonaBess-Next/KonaBess-Next](https://github.com/KonaBess-Next/KonaBess-Next)** — ✅ 成熟活跃方案 (283⭐, 近6天活跃) · `Kotlin` · Forks: 16 · 最近推送: `2026-11-22` · `未归档`
  - 简介：The next generation of KonaBess. Custom GPU overclocking and undervolting tool with granulated voltage for rooted Snapdragon Android devices.
- **[natural-harmonia-gropius/hdr-toys](https://github.com/natural-harmonia-gropius/hdr-toys)** — ✅ 成熟活跃方案 (199⭐, 今日活跃) · `GLSL` · Forks: 7 · 最近推送: `2026-11-29` · `未归档`
  - 简介：HDR Toys is a set of shaders primarily designed to handle HDR-to-SDR color conversion, offering an out-of-the-box experience for mpv-player.
- **[Aryan447/mpvium](https://github.com/Aryan447/mpvium)** — 🌱 近期高潜新秀 (84⭐, 日均+0.92⭐, 今日活跃) · `Kotlin` · Forks: 9 · 最近推送: `2026-11-29` · `未归档`
  - 简介：Sane defaults, pro-level control.  An Android video player powered by mpv and libmpv.
- **[Leonccaa/ReVolta](https://github.com/Leonccaa/ReVolta)** — 🌱 近期高潜新秀 (79⭐, 日均+1.98⭐, 今日活跃) · `Python` · Forks: 3 · 最近推送: `2026-11-29` · `未归档`
  - 简介：Stable, high-throughput inference server for multi-GPU NVIDIA V100 (SM70): Qwen3.8 Flash-Next with AWQ / NVFP4, multimodal input, CPU/disk KV offload, and MTP or DFlash2 speculative decoding.
- **[halt95/merlin-engine](https://github.com/halt95/merlin-engine)** — 🌱 近期高潜新秀 (56⭐, 日均+0.64⭐, 今日活跃) · `Python` · Forks: 11 · 最近推送: `2026-11-29` · `未归档`
  - 简介：Merlin, the vLLM fork for consumer GPUs on Ampere,Ada and more Capable of holding large context pools. checkpoints incl: Qwen 3.8 Flash-Next, Qwen3.8-27B, Nemotron 3.5 Super VL, Ornith 1.5, Hy4 Flash and Inkling 2 mini (
- **[zephel01/Abyss](https://github.com/zephel01/Abyss)** — 🌱 近期高潜新秀 (55⭐, 日均+1.12⭐, 今日活跃) · `C++` · Forks: 11 · 最近推送: `2026-11-29` · `未归档`
  - 简介：Run 50-280 GB MoE LLMs (DeepSeek V4/V4.1 Flash, GLM-5.3-Flash, Qwen3.8-Flash-Next, Ornith) on one consumer GPU: experts spread over VRAM, RAM and NVMe SSD. Browser chat + OpenAI/Anthropic APIs. CUDA, ROCm, DGX Spark.

## 二、高讨论度 GitHub Issues（真实踩坑与社区反馈）
- [ProjectLeonida/mandy: Coordinating who works on what](https://github.com/ProjectLeonida/mandy/issues/14) (评论数: 2500, 状态: open)
- [ProjectLeonida/mandy: Coordinating who works on what (continued from #14)](https://github.com/ProjectLeonida/mandy/issues/1608) (评论数: 2500, 状态: open)
- [Rafael-Del-Valle/ReefVision: Master roadmap: coordinate ReefVision 1.0–2.0 across five hourly development tracks](https://github.com/Rafael-Del-Valle/ReefVision/issues/76) (评论数: 2500, 状态: open)
- [UOR-Foundation/uor-r4: Compute board — shared GPU pods (uor-pod)](https://github.com/UOR-Foundation/uor-r4/issues/2037) (评论数: 2500, 状态: open)
- [mysteropodes/nemo: [NEMO:CHECKINS] Shared hourly orchestrator progress log](https://github.com/mysteropodes/nemo/issues/1062) (评论数: 2500, 状态: open)
- [boburning/portcove: Reconcile Public beta acceptance ownership and worker lanes](https://github.com/boburning/portcove/issues/793) (评论数: 2500, 状态: closed)
- [a91453/railway-game-ios: 工作登記（四）：誰在做什麼、預留的存檔版本、決策編號與 golden schema](https://github.com/a91453/railway-game-ios/issues/2118) (评论数: 2484, 状态: open)
- [Homebrew/homebrew-cask: finding outdated casks with and without appcast](https://github.com/Homebrew/homebrew-cask/issues/55268) (评论数: 1698, 状态: closed)
- [Perkedel/perkedel-astro: (Meme) batch add 2022-12-12](https://github.com/Perkedel/perkedel-astro/issues/34) (评论数: 1273, 状态: open)
- [ValveSoftware/Proton: VRChat (438100)](https://github.com/ValveSoftware/Proton/issues/1199) (评论数: 1203, 状态: open)

---

=== CHANNEL: agy (Google Antigravity Subscription (Google Search Grounding)) ===
# macOS 原生视频播放器集成 libmpv 技术方案广度调研报告（2025–2026）

本报告基于全网公开技术文档、GitHub 仓库/Issue 与社区讨论的广度检索整理，覆盖 macOS 原生播放器集成 `libmpv`、音频功耗、弹幕渲染、番剧跨站 ID 映射、日语字幕生态及 Bangumi API v0 六大技术域。

---

## 1. libmpv 渲染架构、`gpu-next` 与 SwiftUI/AppKit 集成

### 1.1 `libmpv` Render API (`render.h`) 与图形后端现状
- **Render API vs `wid` 嵌入**：
  - 传统 `wid`（Window ID / `NSView` 句柄）嵌入方式依赖较老的窗口接管路径（历史上强绑定 OpenGL 上下文），在 HiDPI/Retina 缩放、线程安全和宿主 UI 合成（例如在视频层上叠加原生 SwiftUI/AppKit 控件与弹幕层）上存在局限。
  - `libmpv` Render API (`render.h`) 允许宿主应用将渲染帧直接绑定或拉取到外部图形上下文，将合成控制权完全保留在宿主侧（如 `NSView` / `CAMetalLayer`）。
- **macOS 上的 `gpu-next` 与 Vulkan-on-Metal 桥接**：
  - `vo=gpu-next` 基于 **libplacebo** 构建，原生提供高精度缩放（如 `ewa_lanczos`）、色彩管理、HDR 色调映射、自定义 GLSL/SPIR-V 着色器与补帧能力（[mpv / libplacebo 相关来源](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQEyhxQQ6j2gyq1ia8lnDi_3ulJM3btjSHnfPJguoyUAVZsqvnZs8kolH2B5MKGaL0Bw1JUkD19NLi-YZ-pDBpGUlIn6-e7wvVboZpbrSSeP4SEAlr6LRsmMOAGJ1sO1-LMYMqg_Wd8C0nM=)）。
  - 由于 macOS 不原生支持 Vulkan，只提供 **Metal**，`gpu-next` 在 macOS 的 `macvk` 路径长期依赖 **MoltenVK** 将 Vulkan 调用转译至 Metal（[MoltenVK 官方](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGh6HMRRiImVH14RlfIUJRQ9ippKK4ttGpqblgX5JQfzIBqzWCOeE4zGtPPV6CM_PmGuPMDqDw0TdJjxtw6DR7YyUG_ef5bUJDrNww7WC8npvYxcVc=)）。
  - **2025–2026 新动向**：Mesa 的 **KosmicKrisp** 在 Apple Silicon 上达成 Vulkan 一致性认证，正在改变 macOS 上 Vulkan-on-Metal 便携层的格局（[Phoronix 报道](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHGy3U6PIWZmQqztOVJHdKBid3iIM40khNgTPwheryXX2MqlqvfnWuyKQiq-ShJO1fa2WH82N9f5rv0YkeqxeCCZPf9S34CdypMG4IlDnDTsU8ppNxemr8H8vjzdnRYYyjG0SMYmPyFDfX4GEBkmg==)）。

### 1.2 IINA 与开源 Swift/AppKit 封装生态对比

| 方案 / 项目 | 架构路径 | 优势 | 局限 / 潜在坑点 |
| :--- | :--- | :--- | :--- |
| **IINA**（[GitHub](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGqyYs9Jj_pXGfqTzyERwjf_rNvDutQRL4ixcycpC64-dLNIj7iGLLiZbml9mGBbmsLM5pW3lItwlyHtN_841TAXcJJLrLtV1ppFS009jxT5Sd6fT0Z-8In8gw_mdTE)） | 传统 `libmpv` OpenGL 渲染上下文为主，长期跟进向 `gpu-next` 迁移 | 生态最成熟、macOS 原生体验标杆、大量现成踩坑经验可借鉴 | OpenGL 在 macOS 已被长期弃用；迁移至 `gpu-next` 需兼顾性能、着色器兼容与 EDR/HDR 稳定性 |
| **MPVKit** | Swift / Objective-C 封装层，管理 `libmpv` 初始化、内存同步与 `NSView` 生命周期 | 极大降低 SwiftUI（通过 `NSViewRepresentable`）集成 `libmpv` 的胶水代码成本，生态热度高 | 受限于上游 `libmpv` 编译产物与 `gpu-next`/MoltenVK 版本打包同步 |
| **mpv-player `cocoa-cb` / 传统 `wid`** | 直接传 `NSView` / 窗口句柄 | 改动小、可直接复用 `vo=gpu-next` 的内建 `macvk` 路径 | 与 SwiftUI 声明式视图树和复杂覆盖层（HUD/弹幕）合成时容易出现层级、缩放闪烁与线程安全坑点 |

- **macOS 分层图形栈常见坑点**（[参考](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQEyhxQQ6j2gyq1ia8lnDi_3ulJM3btjSHnfPJguoyUAVZsqvnZs8kolH2B5MKGaL0Bw1JUkD19NLi-YZ-pDBpGUlIn6-e7wvVboZpbrSSeP4SEAlr6LRsmMOAGJ1sO1-LMYMqg_Wd8C0nM=)）：
  1. **ProMotion（≥120Hz）高刷屏抖动（jitter）**：帧步调与 `CVDisplayLink` / 显示刷新同步易出微卡顿。
  2. **EDR（Extended Dynamic Range）与色彩空间元数据同步**：HDR 内容在窗口拖拽跨屏或切换暗色模式时易丢失高亮元数据。
  3. **窗口 Resize 表面闪烁**：`CAMetalLayer` / Vulkan swapchain 重建期间需严格同步主线程布局与渲染锁。

---

## 2. `ao=avfoundation` vs `ao=coreaudio` 暂停时 CPU 占用问题

macOS 下 `mpv` 音频后端在暂停态持续耗电、CPU 空转及阻止系统休眠，是社区高频反馈的经典问题：

- **`ao=avfoundation` 暂停耗电问题与修复**：
  - 历史上 `--ao=avfoundation` 在播放暂停后仍会持续请求/处理媒体数据更新，导致无谓的 CPU 占用并阻止休眠。
  - 上游已合并修复提交 `4df03a9`（`ao_avfoundation: stop requesting media while paused`），在暂停时明确通知 AVFoundation 进入空闲状态（[mpv Commit/Issue](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHztnjNn1Kk0FgAuUJwzxFKBJGo5cG6xJ2_qTHMRX_4WLIOINYa_i20CsYE3ZGp8Po15gBwmRumib-nckElesG50oixaB95p8fSJd_wCzmbgnkF3kDtx75bLlLCsXDuZvdJ84TcoCfCdal1wZ5Kvl0=)）。
- **`ao=coreaudio` 暂停空转与阻止休眠**：
  - 核心追踪记录包括 **Issue #11617**（*"While paused mpv prevents sleep on Mac, consumes CPU"*，[链接](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHljBkuVEvg24j1njhJUHJ3orEFAfhNVtOmuGTluqa-o20ivzVCTANFgKiZDrGIc4b6xyZWu-yOE7tK-tNorkV45jWgvnjMPzQ3We8aFxtynjwPtJxW5hYiaYPukQeppOvYvnA=)）与 **Discussion #18664**（*"Pausing play causes cpu spin"*，[链接](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFkuWKZE4HcFilmgQeMDMBP-XspQGf2FiA0VWqREgiTV9OLivHOA9u6xsdr8vwAGwZaIJ8jPbgXHBa9VXEiQvam59V_-nuczS0ebR6ig25l-7w1uJCPX2qLrtg6_hnN3t_E4bVI9nAfOw==)）。
  - 现象：暂停后活动监视器仍显示 `Preventing Sleep: Yes`，且 `mpv` 或 `coreaudiod` 持续占用 CPU。
  - **外设热插拔回归**：蓝牙设备（如 AirPods）连接/断开或音频设备切换回调在新版 macOS 上也会偶发触发 CoreAudio 事件循环飙升（[mpv Issue](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFB7HC08zPRTIE09VHTnLV7EJ0x_Jipv7tl5TtiXsvVeJluwl9cNKgLmMRzP-IdM9g2wIz2Bj9_JyRmBvREyjUuuUXQwac8Qq5EZrqNLqIjYsYrlxkZjMSG9VrKolnr6MRh1_g=)）；后台脱管运行另有终端读循环 Bug（**Issue #11795**，[链接](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQEbzuJPzyL_U-XfQh76AEGPs_OLlwJiYGShFLdAjQ4QLnJuw9nAPMN29608WKf98MzZZJxmhz0jwMvzYYGyCHWAf2Uqua-N0733dHexkhvUDMJ3GFwqsoG_0sk_vbeT5wGbbZw=)）。
- **工程建议**：集成时务必锁定包含暂停态修复的较新 `libmpv` 版本，并在播放器设置中暴露 `coreaudio` / `avfoundation` 切换选项，以应对不同 macOS 小版本与蓝牙耳机组合的回归。

---

## 3. GPU 文字纹理缓存弹幕渲染与弹弹play 开放平台

### 3.1 高性能弹幕渲染架构（Metal + CoreText 图集 vs DanmakuKit）
- **Metal + CoreText 纹理图集（Texture Atlas）**：
  - 将 CoreText 排版光栅化后的弹幕字形/条状贴图动态打包进单张或多张 GPU 纹理图集，配合实例化绘制（Instanced Drawing）大幅减少状态切换与 Draw Call。
  - **优势**：在 macOS 4K/5K Retina 与 120Hz ProMotion 屏幕上轻松支撑数千条同屏弹幕满帧流畅滚动，且可直接叠加在 `CAMetalLayer` 上避免 CoreAnimation 图层爆炸。
  - **坑点**：需自行实现字形/弹幕条的 LRU 缓存淘汰、图集碎片整理（Bin Packing）及描边/阴影的 SDF 或预烘焙处理。
- **DanmakuKit**：
  - Apple 生态中成熟的高性能弹幕渲染框架（多用于 iOS/macOS 客户端），开箱提供轨道碰撞检测、异步绘制与队列管理，适合快速落地；若追求极致与 Metal 视频层零拷贝合成，通常会在其轨道调度思路之上自研 Metal 渲染后端。

### 3.2 弹弹play 开放平台 API 与匹配接口
- **核心匹配接口**：`/api/v2/match`（[开源客户端参考 1](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQEJvss3Tl60gezwc-RIM8mG3YZBAkH2uGpPxzLnTo-6ucCQSPgxjHa1Zdtz2JwTnjfWgJ0u5voFRla8TVPIzCccRmC0ZJ52fMr8eNAlJSaiFyIE8XClVB2EI-ww)、[扩展参考 2](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQG7TtMa3zZd6Q9YIizjpUZnXbCZkOQreRcJHLJGMQzsknGJV7MyXi7NOHk2tB-G3Ho6CL78z3WDiR4O5ad0-_9W2GovNGw7Inaw8CkXb3Csy180bJLVRYJPUjvkpniB)）。
- **匹配机制**：客户端提取本地视频的文件名、文件大小、文件头部哈希（如 MD5）与视频时长提交给开放平台，服务端返回识别出的番剧名与精确单集编号 `EpisodeId`，随后据此拉取对应时间轴弹幕（[接口流程说明](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQEhe4BySUrqHKD-6inekbcQrjlVqinXwqcenqn8qRrVfnF6R85RXHqURxPG_I81uZvyuOXHF4tspHJUaGyv3uB1ub2q5_SMx598Kn1iJbpTXr0CgSch1pRfU31r8DAKmYy_4qOEx_AmuiM=)）。
- **注意**：开放平台对第三方接入有 AppId/AppSecret 签名鉴权及调用频率限制，客户端设计应做好本地弹幕缓存与请求节流。

---

## 4. 番剧跨站 ID 映射离线表与文件名解析

### 4.1 主流跨站 ID 映射数据源对比

| 项目 | 定位与覆盖字段 | 生态热度与维护状态 | 优势与局限 |
| :--- | :--- | :--- | :--- |
| **`Fribb/anime-lists`**（[GitHub 1](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGPu0k_fQgK0BP_FzhfkzdhGTbGJ8M3rnUW7YffQ0ScjSU13dm7Ex2cVcHj39K0zzQcdxgR6mOLhfSsN5am5KmXnbwBx8zis1iNugq40_rtE4BI0KeHh18P_00=)、[GitHub 2](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGtpmJNla0bYXOVpL64a6n4oVO_7gAI_oOr4fVgeE3R-bZvxPRt4B_FBZySjj2VclzuDHf7Wp1QCCQbFwdfjnuo8ER3QGYWWrMgdrOAO10=)） | 串联 AniDB、MAL、AniList、TVDB、TMDB、IMDb 等核心站点 ID | 极高，持续活跃更新，是多个自动化工具的上游底座 | 剧集级映射稳定权威；但对中文站 Bangumi 的覆盖并非其核心目标 |
| **`anime-offline-database`**（manami-project，[来源 1](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQG_eImB8Znaz_ER7xLyym5e20PEEOeu5eFgXzhbQ7Wo80IEWPkZQr1dfkqnZHU9BA9_ftNP5N5__DmyJ2J6qZHOgYJgsg7aMwXfSB22WNeOaWNpZBAkblfmx5RnuV5_7JUE_0S5lolD5fEWu9Itqyxm1NECyJc0ob-wVg==)、[SourceForge](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHWJ6gGjZ3EKF_Oc8pzBOA6UTZONOut0VBrVC0m8sgc0f8zT9qvl1_2S8T0JnTcGKLyL0Dk7Kl4O7RgJN5bR6ZLEItYWE9gbbQEpkhLu8o-5nGMgNSIFUMDVn__ajC7MQmhdYqvETt2mKRaGjfWje2u3r35Imw=)） | 聚合 MAL、AniList、Kitsu、TMDB 等基础元数据与跨站链接的巨型 JSON 库 | 极高，每周自动构建发布 | 离线查询极快、涵盖作品极全；偏条目标题级（Subject-level），不解决多季拆合的精确单集偏移 |
| **`Kometa-Team/Anime-IDs`**（[GitHub](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFStvsW_5pl1eCDIAoQKzF7EraZocHvIVlP6W8B1_BkaKkcAnwKnwoBaS0ND9PZ0IPMv_IOiLRTmr0JaqhKVaRSjE0MFiLeCi0PtXto181B0iNtNRZm6sGH1kenJXQ5)） | 面向 Kometa（原 Plex Meta Manager）优化的 AniDB ↔ MAL/AniList/TVDB/IMDb 映射集 | 高，伴随 Kometa 社区维护 | 针对 Plex/Jellyfin 刮削场景做了清洗；同样以欧美主流库为主 |
| **`anibridge-mappings`**（[GitHub 1](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHQ7-ScwMjfG42lfvo5RJv9DrbM6D4O4QNrwPT-necRVdhzG3S1ARkVJfIj0FABjp0sYVw0yQgdjO5zGBn6EHvyDSLpKAfFqWIwh_wAOTYbcHF4sBScQ62098E3N4wXHo1qUy34ElCfV0I=)、[GitHub 2](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHvlYXpbhmdGr3rSrlQz5Xm5C8Ay5eY7Qb6Yo9jAVGMj4cn6wIJ6o6Y9T_kYIrvYNlH_liFmLDYzuJ4pB_aw4uaVck5Vmr3T7Lx3SaqNoM3OoYsbuAf_Me4YQswFyuFRpOt8WrKjQ==)） | PlexAniBridge 继任映射管线，支持 **单集级 + 剧集级** 跨 AniDB/AniList/MAL/TMDB/TVDB/IMDb 映射（[Reddit 讨论](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHW5v4rxUkHKJLUEDrfuLuByxuIB187FhEHB15VBhk1AhsCl2XTGFOXit3bi8hlRk-MQyi0JnC5uJzr_noGwjSID8ih2_o5uyPC1EWK5aMVTvhbLFvO7CpvvRXr6gY6H5xv0Cv-DO0_LM670YS7QJkXrEkGz7AfXYkUsAPnKh_6V84zJ6uAAFAarCmV6noX4nLMj8Hl8EsoOib8)） | 2025–2026 快速升温的新一代标准 | 专门解决 TMDB/TVDB（按季合并）与 AniDB/MAL（按期拆分）之间的集数错位难题 |
| **`bangumi-data`** | 大中华区放送番剧结构化元数据与各站放送链接，与 Bangumi（`bgm.tv`）高度同步 | 中文圈维护稳定 | 补齐 Bangumi ID 映射的关键桥梁，但在老番/冷门 OVA 上需与 Bangumi Archive 或标题匹配互补 |

- **TMDB/TVDB/AniDB → Bangumi 映射工程建议**：单一离线表无法 100% 覆盖“欧美库 → Bangumi”链路，主流做法是以 **`Fribb/anime-lists` + `anibridge-mappings`** 解决欧美库与单集对齐，再通过 **`bangumi-data`**（及 Bangumi 官方离线 Archive / 标题日文原名 + 首播年份二次校验）桥接到 Bangumi `subject_id`。

### 4.2 文件名解析：`anitopy` vs `aniparse`
- **`anitopy`**：轻量级、规则成熟度最高的番剧文件名解析库（原 C++，有 Python 及多语言移植），能高准确率提取字幕组、番名、集数、分辨率、编码等信息，是当前最主流的方案。
- **`aniparse`**：类似 `anitopy` 的解析器/移植实现，适用于需要更现代语言绑定或扩展词法规则的场景，但社区验证广度略逊于 `anitopy`。

---

## 5. 日语字幕源（Kitsunekko vs Jimaku.cc）与时间轴自动对齐

### 5.1 `kitsunekko.net` 现状与最佳替代源 `Jimaku.cc`
- **`kitsunekko.net`**：老牌日语生肉字幕目录站（`.srt` / `.ass`），但采用传统开放目录索引结构，文件命名与归档长期较为杂乱，抓取维护成本高（[Reddit 社区对比](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFScl9jCDg8XBLjPWcAns_vyKKWpx0wde5ZWujlEJSPIWfmBYK5_toSgheNxk3BdReE9FERyDD9YFhHfj8fFY01XCNkU_kMyjSOYRM1SKDYHqIoCq6ExsYubEtrfVjIhQxl6WxqrwikZCiTzaU3_SsnadtxwzroOVU72v4xZ70SyNm9qaPf5eGhlyJyToMj5M5Gv5q3C7UBhldwx3kpVgOZ)）。
- **`Jimaku.cc`（强烈推荐的现代替代方案）**：
  - 被社区公认为 Kitsunekko 的现代继任者：不仅完成了绝大多数历史 Kitsunekko 字幕的迁移，还通过自动化脚本持续同步新字幕（[Reddit 讨论](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFScl9jCDg8XBLjPWcAns_vyKKWpx0wde5ZWujlEJSPIWfmBYK5_toSgheNxk3BdReE9FERyDD9YFhHfj8fFY01XCNkU_kMyjSOYRM1SKDYHqIoCq6ExsYubEtrfVjIhQxl6WxqrwikZCiTzaU3_SsnadtxwzroOVU72v4xZ70SyNm9qaPf5eGhlyJyToMj5M5Gv5q3C7UBhldwx3kpVgOZ)）。
  - **结构化与官方 API**：深度绑定 **AniList ID**，提供现代 Web 界面、用户体系与官方 **Token 鉴权 REST API**（[Jimaku 插件参考](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQEnnC1r0JYTJUmPgM7ZM9b8LzLc6xDFgVZC6rc7N7tFjn1ykH_TEc7INKVClfIPqS6LPZ7AhWj6DAnxzXHOFe12h59CDzTq-P7xMOcobvUJ1iiW4v53XvQ3Qlv5)）。
  - **周边生态活跃**：已有 `jimaku-dl`（支持直接挂载 mpv 下载并联动对齐，[GitHub](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFSUgq_6LbxvZ-cpJzjydj9frcRibfkBvFLMTkZm9nRqTd73TO99msezqAe265cCNI9r3SmrtrVstcu2FKImR1pkTklDI4gbzVGieVvI_FLudM7rF-FFvYrfuBl)）、`Jimakufin`（Jellyfin/Emby 插件）及 `Jimaku-Player-Reloaded`（流媒体外挂脚本，[GitHub](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFpgEYfyvXoZkMOoN7VAFPMxnnZIG4TXSYQqrn0hF1gYJugmHVEpVjtdqcr8RbihzVoPDML2Y28J2xDnCpqdSRR2j6lD0vb_OPtDMd43u482u07pa3WvgO_BbqawovM0rd2MP8RIg==)）。对 macOS 播放器而言，**直接对接 Jimaku.cc API + AniList ID 映射**远比爬虫抓取 Kitsunekko 稳定可靠。

### 5.2 字幕时间轴自动对齐：`alass` vs `ffsubsync`
- 针对 WEB 源与 BD Rip 之间常见的片头/广告/过场偏移，社区主流 CLI 对齐方案为 **`alass`**（Rust 编写，速度极快，支持双语参考字幕或音频 VAD 对齐，能处理局部段落删减/插入）与 **`ffsubsync`**（Python 生态成熟，基于语音活动检测与 FFT 互相关对齐全局偏移，常被 `jimaku-dl` 等工具默认集成，[参考](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFSUgq_6LbxvZ-cpJzjydj9frcRibfkBvFLMTkZm9nRqTd73TO99msezqAe265cCNI9r3SmrtrVstcu2FKImR1pkTklDI4gbzVGieVvI_FLudM7rF-FFvYrfuBl)）。
- **macOS 原生打包权衡**：`alass` 为单二进制原生可执行文件，极易随 macOS `.app` 打包且运行快；`ffsubsync` 依赖 Python/NumPy/FFmpeg 运行环境，打包体积大，更适合作为外部可选 CLI 钩子调用。

---

## 6. Bangumi API v0 收藏/单集进度与 OAuth

- **接口体系**：Bangumi（`bgm.tv`）提供结构清晰的 RESTful **API v0**（`/v0/...`），覆盖条目详情查询、每日放送日历、用户条目收藏状态（想看/在看/看过等）以及**单集进度（Episode Collection）**的查询与更新（[Bangumi API 文档](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFFGtfAhdIxDJpGZcYjZkEI8XEL12R0iXzTWpQT_uaHQmTdxsx6c8BxoVVVI8ZVFoeQbKsZH7tgarrPKs1T-cq2JTmk9aSSXCL6ginob3x4arUz1bU=)）。
- **鉴权方式**：
  - 面向多用户分发的客户端采用标准 **OAuth 2.0** 授权流程获取 Access Token / Refresh Token。
  - 面向个人自用或快速开发调试，官方提供个人 **Access Token** 生成入口（`next.bgm.tv/demo/access-token`），通过 `Authorization: Bearer <token>` 即可直接读写用户收藏与单集进度，并务必在请求头中规范携带自定义 `User-Agent`（含应用名、版本与项目地址），否则易触发风控拦截。

---

## 7. 总结与选型优先级建议

1. **视频内核**：优先采用 `libmpv` Render API + `NSView`/`CAMetalLayer`（可基于 **MPVKit** 起步），在 `gpu-next`（MoltenVK/Mesa KosmicKrisp）与传统 OpenGL 间做好特性探测与降级开关；音频后端锁定含暂停修复的最新版 `libmpv` 并允许用户切换 `coreaudio`/`avfoundation`。
2. **弹幕管线**：中短期可用 **DanmakuKit** 思路结合 **弹弹play `/api/v2/match`** 快速跑通；追求 4K/120Hz 极致性能时自研 **CoreText + Metal 纹理图集**渲染层。
3. **元数据与追番同步**：文件名解析选 **`anitopy`**；跨站映射组合 **`Fribb/anime-lists` + `anibridge-mappings` + `bangumi-data`**；进度同步直连 **Bangumi API v0**（支持 OAuth + Personal Access Token 双模式）。
4. **日语字幕生态**：放弃直爬 `kitsunekko.net`，首选 **Jimaku.cc 官方 API**（通过 AniList ID 精确匹配），内置原生 **`alass`** 二进制实现一键时间轴对齐。

---

=== CHANNEL: codex (OpenAI ChatGPT Personal Subscription (Server-side web_search)) ===
# macOS 原生视频播放器集成 libmpv｜2025–2026 取证笔记

**截至 2026-11-29，SwiftUI 内嵌播放器可走 `NSViewRepresentable` + AppKit OpenGL Render API，弹幕可以用独立的 Metal 层。** mpv 0.41.0 和 0.42.0 的发布版 Render API 均未提供 Metal 或 Vulkan 渲染目标。一个重要的新进展是，mpv 已于 **11 月 22 日**将 `gpu-next` 合入 Render API 的 `master`，macOS 可继续沿用 OpenGL 接口。独立 mpv 窗口的 `gpu-next + macvk` 是另一条输出路径，两版上游源码都没有接入宿主 `NSView` 的 `wid` 分支。 [Apple `NSViewRepresentable`](https://developer.apple.com/documentation/swiftui/nsviewrepresentable) · [mpv 0.42.0 `render.h`](https://github.com/mpv-player/mpv/blob/v0.42.0/include/mpv/render.h) · [合并 PR #18845](https://github.com/mpv-player/mpv/pull/18845) · [macOS 窗口源码](https://github.com/mpv-player/mpv/blob/v0.42.0/video/out/mac_common.swift#L25-L69)

取证使用六轮内置 Web 搜索，并打开关键文档、版本标签、源码和 Issue 复核。性能数字来自原作者或维护者的公开实测。本次未运行播放器、执行带凭据的请求或下载全量映射快照。

## 1. 视频输出、SwiftUI 嵌入与 IINA

| 路线 | 证据与适用边界 |
|---|---|
| **宿主控制渲染的 `vo=libmpv`** | 【一手实证】0.41.0 的 `render.h` 列出 OpenGL 和软件渲染 `sw`。0.42.0 增加 Windows 的 D3D11。macOS 的公开硬件渲染目标仍是 OpenGL FBO。回调负责通知，宿主在自己的渲染队列调用 `mpv_render_context_render`，并保证创建时使用的 GL context 在调用线程上处于 current 状态。 [0.41.0 `render.h`](https://github.com/mpv-player/mpv/blob/v0.41.0/include/mpv/render.h) · [0.42.0 `render.h`](https://github.com/mpv-player/mpv/blob/v0.42.0/include/mpv/render.h) |
| **mpv 管理窗口的 `vo=gpu-next` + `macvk`** | 【一手实证】0.41.0 起，独立播放器优先使用基于 libplacebo 的 `gpu-next`。macOS 可用 `--vo=gpu-next --gpu-api=vulkan --gpu-context=macvk` 明确选路。该上下文需要已初始化的 `NSApplication`，由 mpv 创建 `MetalLayer`，通过 `vkCreateMetalSurfaceEXT` 绑定，MoltenVK 负责 Vulkan 到 Metal 的转换。手册把 `macvk` 标为实验性，构建还要启用 Cocoa、Vulkan 和 Swift。 [0.41.0 发布说明](https://github.com/mpv-player/mpv/releases/tag/v0.41.0) · [0.42.0 手册](https://mpv.io/manual/stable/#options-gpu-context) · [`context_mac.m`](https://github.com/mpv-player/mpv/blob/v0.42.0/video/out/vulkan/context_mac.m#L59-L99) · [Meson 构建条件](https://github.com/mpv-player/mpv/blob/v0.42.0/meson.build) · [KhronosGroup/MoltenVK](https://github.com/KhronosGroup/MoltenVK) |
| **用 `wid` 将 `macvk` 嵌入现有 `NSView`** | 【一手实证】上游 0.41.0、0.42.0 的 `MacCommon.config` 都初始化自己的 view 和 window，`Common.initWindow` 创建 mpv 自己的 `Window`。`wid` 手册列出 X11、Win32、Android 的句柄语义，macOS 无对应约定。【推断/待核实】把 `NSView` 或 `CAMetalLayer` 指针转成整数传给这两版的 `macvk`，无法据此实现嵌入。若采用 fork，需核验其宿主 layer、尺寸、显示同步和销毁路径。 [0.41.0 `MacCommon`](https://github.com/mpv-player/mpv/blob/v0.41.0/video/out/mac_common.swift) · [0.42.0 `MacCommon`](https://github.com/mpv-player/mpv/blob/v0.42.0/video/out/mac_common.swift) · [`Common.initWindow`](https://github.com/mpv-player/mpv/blob/v0.42.0/video/out/mac/common.swift#L73-L106) · [`wid` 手册](https://mpv.io/manual/stable/#options-wid) |
| **11 月合入的 Render API `gpu-next`** | 【一手实证】旧提案 #16818 已关闭，实际合入的是 #18845，提交为 `37d7b13`，晚于 11 月 5 日发布的 0.42.0。新参数是 `MPV_RENDER_PARAM_RENDERER`，未指定时优先 `gpu-next`，初始化失败时回退 `gpu`。新实现可向 OpenGL 和 D3D11 目标渲染，软件后端忽略该参数。macOS 仍可使用原有 OpenGL 接口，同时获得新渲染器。 [0.42.0 发布记录](https://github.com/mpv-player/mpv/releases/tag/v0.42.0) · [旧 PR #16818](https://github.com/mpv-player/mpv/pull/16818) · [合并 PR #18845](https://github.com/mpv-player/mpv/pull/18845) · [合并提交的 `render.h`](https://github.com/mpv-player/mpv/blob/37d7b13/include/mpv/render.h) |

- **【一手实证】IINA 的实现与采用进度。** `iina/iina` 1.5.0 将依赖升至 mpv 0.41.0。1.5.2 源码仍由 `MPVController` 以 `MPV_RENDER_API_TYPE_OPENGL` 创建上下文，`ViewLayer` 继承 `CAOpenGLLayer` 并使用独立 GL 队列。维护者 10 月称 `gpu-next` 是下一阶段重点，11 月在 M1 与 Intel Mac 上验证了上游 PR 的 mpv CI 构建。发布版采用仍待确认。合并后另有 VideoToolbox 直解路径上的 GLSL 编译问题记录，值得进回归样本。 [IINA 1.5.0](https://github.com/iina/iina/releases/tag/v1.5.0) · [1.5.2 `MPVController`](https://github.com/iina/iina/blob/v1.5.2/iina/MPVController.swift) · [1.5.2 `ViewLayer`](https://github.com/iina/iina/blob/v1.5.2/iina/ViewLayer.swift) · [IINA #6479](https://github.com/iina/iina/issues/6479) · [上游测试讨论](https://github.com/mpv-player/mpv/pull/18845) · [mpv #18903](https://github.com/mpv-player/mpv/issues/18903)
- **【一手实证】可复用的 Swift 工程。** `mpv-player/mpv` 的 `CocoaCB` 和 `LibmpvHelper` 是现代 OpenGL Render API 的上游参考。`limboy/owl` 是 SwiftUI macOS 播放器完整工程，发布包自带 libmpv。`mpvkit/MPVKit` 提供 SwiftPM 二进制依赖，已核对的 1.0.0 对应 mpv 0.41.0。`karelrooted/MPVKit` 是另一个项目，提供 SwiftUI 示例，作者将其 `gpu-next` 路径标为 WIP。`zinoio/MPVKit` 的 Metal 路径由包装层实现，README 列出 `sw → Metal EDR`，以及 iOS/tvOS 的 OpenGL 到 Metal 路径。 [上游 CocoaCB](https://github.com/mpv-player/mpv/blob/v0.42.0/video/out/cocoa_cb_common.swift) · [上游 LibmpvHelper](https://github.com/mpv-player/mpv/blob/v0.42.0/osdep/mac/libmpv_helper.swift) · [limboy/owl](https://github.com/limboy/owl) · [mpvkit/MPVKit 1.0.0](https://github.com/mpvkit/MPVKit/releases/tag/1.0.0) · [karelrooted/MPVKit](https://github.com/karelrooted/MPVKit) · [zinoio/MPVKit](https://github.com/zinoio/MPVKit)
- **【推断/待核实】`libmpv-swift`、Outplayer、Infuse。** `libmpv-swift` 这个名称未定位到可唯一核验的仓库，可用已确认的 Swift 包装工程作为替代参考。Outplayer 官方页确认其面向 iOS，本次未取得足以确认其当前渲染路径的开发者源码。Firecore 公开了 `firecore/FFmpeg`，可作为其公开组件的线索，Infuse 完整播放内核、合成方式和是否使用 libmpv 仍待核实。 [Outplayer 官网](https://outplayer.app/) · [Infuse 官网](https://firecore.com/infuse) · [Firecore 开源仓库](https://github.com/firecore) · [firecore/FFmpeg](https://github.com/firecore/FFmpeg)
- **【推断/待核实】渲染验证基线。** 稳定版内嵌路线可用 IINA 式 OpenGL 作为基线，再用固定到合并提交的构建比较 `gpu` 与 `gpu-next`。验证项优先放在 Retina 缩放、切屏、暂停重绘、VideoToolbox、HDR 和 Dolby Vision 样片。Mike Connelly 的文章和配置仓库记录了独立 `macvk` 路径的实际使用，测试机包括 M1 Max 与 M4，其结果适用于所列配置。 [上游现代渲染头文件](https://github.com/mpv-player/mpv/blob/37d7b13/include/mpv/render.h) · [Mike Connelly 技术文章](https://freetime.mikeconnelly.com/archives/5371) · [作者测试环境](https://github.com/classicjazz/mpv-config/blob/master/mpv.conf)

## 2. 暂停 CPU 占用与音频输出

| 路线 | 已核实问题与修复 |
|---|---|
| **`ao=coreaudio`** | 【一手实证】历史 Issue #11617 在有音轨、暂停后观察到 `coreaudiod` 持续耗 CPU，且 mpv 阻止系统睡眠。修复 #13663 对短暂停保留快速恢复，空闲超时后停用 Audio Unit。0.42.0 源码中的超时为 **7 秒**。 [Issue #11617](https://github.com/mpv-player/mpv/issues/11617) · [修复 #13663](https://github.com/mpv-player/mpv/pull/13663) · [0.42.0 CoreAudio 源码](https://github.com/mpv-player/mpv/blob/v0.42.0/audio/out/ao_coreaudio.c) |
| **`ao=avfoundation`** | 【一手实证】使用 `AVSampleBufferAudioRenderer`，支持空间音频。IINA #6445 的维护者在暂停后连接 AirPods 的场景，用 IINA 和显式指定 `--ao=avfoundation` 的 mpv 都复现了约一核忙循环。0.42.0 暂停只将 synchronizer rate 设为 0，设备通知仍会重启供数。#18788 在暂停时停止供数请求，设备切换后按暂停状态决定是否重新供数，于 **11 月 14 日**合入 `master`，里程碑为 0.43.0。修补构建的同一复测中，设备事件只出现约 `0.4% → 1.2%` 的短暂变化。 [音频输出手册](https://mpv.io/manual/stable/#audio-output-drivers-ao) · [IINA #6445 复测](https://github.com/iina/iina/issues/6445) · [0.42.0 AVFoundation 源码](https://github.com/mpv-player/mpv/blob/v0.42.0/audio/out/ao_avfoundation.m#L134-L201) · [修复及复测 #18788](https://github.com/mpv-player/mpv/pull/18788) |
| **设备切换与 A/V 同步** | 【一手实证】#18412 报告播放中由 macOS 切换输出设备时，AVFoundation 会出现重启、A/V 失同步和掉帧。#18820 另记录后台暂停时的 100% CPU。手册也提示，从 app bundle 外启动后开启空间音频可能卡住。 [mpv #18412](https://github.com/mpv-player/mpv/issues/18412) · [mpv #18820](https://github.com/mpv-player/mpv/issues/18820) · [AVFoundation 手册](https://mpv.io/manual/stable/#audio-output-drivers-ao) |

**【推断/待核实】选型。** 默认采用 CoreAudio，空间音频用已包含 #18788 的 AVFoundation 构建单独验证。用同一份带音轨媒体比较两个 AO，覆盖暂停超过 7 秒、暂停时连接或断开蓝牙设备、恢复播放，分别观察应用进程、`coreaudiod`、睡眠断言和掉帧。 [CoreAudio 修复](https://github.com/mpv-player/mpv/pull/13663) · [AVFoundation 修复与采样](https://github.com/mpv-player/mpv/pull/18788)

## 3. Metal 弹幕渲染与弹弹play

- **【一手实证】字形图集有可复用实现。** Warren Moore 的 *Metal by Example* 演示了用 Core Text 取得字形轮廓、生成 SDF 图集，再用排版结果和图集坐标构造 Metal 网格。`migueldeicaza/SwiftTerm` 有 Apple 平台 Metal 字形缓存源码，`DJBen/MSDFTextRender-Metal` 提供 CoreText 排版与 MSDF 渲染示例。`qyz777/DanmakuKit` 提供弹幕播放、暂停和资源回收等实现，README 的平台要求为 iOS，可参考行为和轨道设计。 [Metal 文字渲染技术文章](https://metalbyexample.com/rendering-text-in-metal-with-signed-distance-fields/) · [SwiftTerm Metal 渲染器](https://github.com/migueldeicaza/SwiftTerm/blob/main/Sources/SwiftTerm/Apple/Metal/MetalTerminalRenderer.swift) · [DJBen/MSDFTextRender-Metal](https://github.com/DJBen/MSDFTextRender-Metal) · [qyz777/DanmakuKit](https://github.com/qyz777/DanmakuKit)
- **【推断/待核实】两种缓存粒度。** 整条弹幕纹理上手快，适合先验证轨道和交互，显存成本随不同文案及样式增长。动态字形图集适合高密度中日文弹幕，用 CoreText 排版后按实际字体和 glyph ID 缓存，按图集页批量绘制。字形缓存未命中时再栅格化和上传，每帧只更新可见实例的位置。弹幕位置跟随播放时间，暂停时停止连续绘制，seek 后重建可见集合。性能比较用相同弹幕样本记录帧耗时、图集上传量和显存。 [Metal 图集示例](https://metalbyexample.com/rendering-text-in-metal-with-signed-distance-fields/) · [Apple Metal 实例绘制](https://developer.apple.com/documentation/metal/mtlrendercommandencoder/drawprimitives(type:vertexstart:vertexcount:instancecount:))
- **【一手实证】弹弹play 匹配。** `POST /api/v2/match` 接收去掉目录和扩展名的 `fileName`、整个文件的 `fileSize`、文件前 16 MiB 的 MD5（32 个十六进制字符），可选时长和 `matchMode`。精确命中返回 `isMatched=true` 和唯一候选。文件名模糊匹配返回排序候选，可做人工选择。以弹弹play 的 `episodeId` 调用 `GET /api/v2/comment/{episodeId}?withRelated=true` 拉取关联弹幕，接口可返回 `302`。旧 `related`、`extcomment` 接口于 2026 年 4 月下线。 [弹弹play OpenAPI](https://api.dandanplay.net/swagger/v2/swagger.json) · [官方变动日志](https://doc.dandanplay.com/open/changelog.html)
- **【一手实证】接入身份。** 开放平台文档要求申请 `AppId`，并说明签名模式和凭证模式。桌面端推荐签名模式，使用 `X-AppId`、`X-Timestamp`、`X-Signature`，签名输入的 path 去掉域名和 query。匹配、搜索、取弹幕属于应用接入后的公开接口，用户专属操作另有登录与权限要求。 [弹弹play开发者接入指南](https://doc.dandanplay.com/open)

## 4. 离线 ID 映射、覆盖率与文件名解析

| 数据源 | 【一手实证】可用于什么 |
|---|---|
| **Fribb/anime-lists** | 以 AniDB 合并多源，可查 TMDB、TVDB、MAL、AniList 等，含部分 season 和 episode offset。TMDB 的 TV 与 movie 使用独立 ID 空间。 [仓库与字段格式](https://github.com/Fribb/anime-lists) |
| **manami-project/anime-offline-database** | 标题、别名、番剧元数据及 AniDB、AniList、MAL、Kitsu 等交叉引用。原仓库于 **2026-07-04** 归档，末期快照报告 41,537 条记录，其中 14,517 条带 AniDB 引用。两个数字度量的是该数据集自身。 [仓库及统计](https://github.com/manami-project/anime-offline-database) |
| **Kometa-Team/Anime-IDs** | 以 AniDB 为起点，自动聚合 MAL、AniList、TVDB、IMDb、TMDB 等字段，可作为 Fribb 边的补充。部分字段允许多个候选。 [来源和字段说明](https://github.com/Kometa-Team/Anime-IDs) |
| **anibridge/anibridge-mappings** | 提供 AniDB、AniList、MAL、TMDB、TVDB、IMDb 的集级关系，发布 JSON、压缩快照、统计和来源记录。遇到非标准 TMDB/TVDB 排序，可查其自定义映射约定。 [仓库与发布格式](https://github.com/anibridge/anibridge-mappings) · [自定义排序与映射](https://anibridge.eliasbenb.dev/mappings/custom-mappings/) |
| **bangumi-data/bangumi-data** | `sites` 可在同一番组中记录 Bangumi、TMDB、AniDB、AniList、MAL，可用作直连表。实际数据同时存在 `tv/209867`、`movie/...`、`tv/.../season/3` 等形式。数据使用 CC BY 4.0。 [字段定义](https://github.com/bangumi-data/bangumi-data/blob/master/data.d.ts) · [实际月度数据](https://github.com/bangumi-data/bangumi-data/blob/master/data/items/2023/09.json) · [授权说明](https://github.com/bangumi-data/bangumi-data#license) |
| **bangumi/Archive** | 官方每周导出 wiki，可用动画 `subject`、名称、日期、平台、原始 `infobox`，以及含 `subject_id`、`sort`、`type` 的 `episode` 数据建立离线索引。`aux/latest.json` 给出最新快照地址。 [导出字段](https://github.com/bangumi/Archive) · [最新快照元数据](https://raw.githubusercontent.com/bangumi/Archive/master/aux/latest.json) |

- **【一手实证】确实能接通三站。** 《葬送的芙莉莲》首季在 `bangumi-data` 中是 Bangumi `400602`、TMDB `tv/209867`、AniDB `17617`。`Anime-Lists/anime-lists` 的 XML 将同一 AniDB ID 连到 TVDB `424536` 第 1 季。同一个 TVDB series ID 对应多个 AniDB 条目的情况也能在该 XML 看到，季号须保留。 [bangumi-data 记录](https://github.com/bangumi-data/bangumi-data/blob/master/data/items/2023/09.json#L1-L135) · [Anime-Lists 映射 XML](https://raw.githubusercontent.com/Anime-Lists/anime-lists/master/anime-list.xml)
- **【推断/待核实】全量覆盖率。** 本次核实了 TMDB、AniDB 直连和 TVDB 经 AniDB 转接的实例，未获得这三条路径全量、同口径的 Bangumi 命中率。可用固定版本的实际媒体库作为分母，按 `(站点, 媒体类型, ID, 季)` 去重，分别统计直接唯一命中、经一跳后唯一命中、多候选和缺失。单集 `episode_id` 的唯一命中率另计。对分割放送、SP、剧场版、总集篇和绝对集号保留人工确认，避免把系列级匹配直接用于写进度。 [Fribb 映射格式](https://github.com/Fribb/anime-lists) · [AniBridge 集级关系](https://github.com/anibridge/anibridge-mappings) · [Bangumi 章节定义](https://github.com/bangumi/Archive)
- **【一手实证】文件名解析。** `igorcmoura/anitopy` 基于 Anitomy，可抽取标题、年份、集号、字幕组和发布版本。`MeGaNeKoS/Aniparse` 的 2.0.0 于 2026 年 2 月发布，改用位置、上下文、关键词等信号评分。【推断/待核实】将解析值用于候选检索，再以季号、集范围和条目类型确认身份。 [igorcmoura/anitopy](https://github.com/igorcmoura/anitopy) · [MeGaNeKoS/Aniparse](https://github.com/MeGaNeKoS/Aniparse) · [PyPI 2.0.0](https://pypi.org/project/aniparse/2.0.0/)

## 5. 日语字幕源与时间轴对齐

- **【一手实证】Kitsunekko 原站目录仍可读取。** 首页分别链接英文 `dirlist.php?dir=subtitles/`、日文 `dirlist.php?dir=subtitles/japanese/`。日文目录按作品名称列出子目录，样例页能读到带 `S01E##`、发行源和语言标记的字幕文件链接。`Ajatt-Tools/kitsunekko-tools` 已实现镜像抓取，原站也链接了 `Ajatt-Tools/kitsunekko-mirror`。【推断/待核实】HTML 索引具备解析条件，批量抓取规则仍未知。本次未能读取 `robots.txt`，也未验证全站下载或更新频率。 [原站首页](https://kitsunekko.net/) · [日文目录](https://kitsunekko.net/dirlist.php?dir=subtitles/japanese/) · [作品目录样例](https://kitsunekko.net/dirlist.php?dir=subtitles%2Fjapanese%2FAkebi-chan+no+Sailor-fuku%2F) · [镜像项目](https://github.com/Ajatt-Tools/kitsunekko-mirror) · [robots.txt](https://kitsunekko.net/robots.txt)
- **【一手实证】Jimaku 更适合做播放器在线查询。** `Rapptz/jimaku` 将项目定位为 Kitsunekko 的后继，并保留导入条目。API 可以 `GET /api/entries/search?anilist_id=…` 获取 Jimaku 条目，再用 `GET /api/entries/{id}/files?episode=…` 取文件清单和下载地址。`Authorization` 直接填写 API key。`episode` 是基于文件名的尽力匹配，电影会忽略它。客户端应处理 `429`，并在候选文件中核对发布版本。 [Jimaku 官方帮助](https://jimaku.cc/help) · [API 文档](https://jimaku.cc/api/docs) · [路由与参数源码](https://github.com/Rapptz/jimaku/blob/master/src/routes/api/entries.rs) · [认证源码](https://github.com/Rapptz/jimaku/blob/master/src/routes/api/auth.rs)
- **【一手实证】`kaegi/alass`** 能处理固定偏移、帧率差和中段剪辑造成的分段偏差，可以用视频或已对齐字幕作为参考，支持 SRT、SSA/ASS、IDX。作者公布了自己的数据集和性能结果。【推断/待核实】它适合电视录制版与剪辑版之间的对齐验证，原项目数字无法直接代表日番库的成功率。 [kaegi/alass 算法、格式与基准](https://github.com/kaegi/alass#performance-and-results)
- **【一手实证】`smacke/ffsubsync`** 用语音活动检测和 FFT 相关性寻找偏移，能采用视频音轨或参考字幕。当前 README 已记录实验性的 `--split-penalty`，用于中段插入或删减。【推断/待核实】同剪辑版可先走常规对齐，存在多处剪辑差时对照 alass。两者都应先确认集号和音轨，再人工抽查片头、中段和片尾。 [smacke/ffsubsync 算法](https://github.com/smacke/ffsubsync#how-it-works) · [分段限制](https://github.com/smacke/ffsubsync#limitations)

## 6. Bangumi API v0 收藏、单集进度与 OAuth

以下路径使用 `https://api.bgm.tv`。写入请求以 `Authorization: Bearer <access_token>` 鉴权。 [Bangumi v0 OpenAPI](https://bangumi.github.io/api/) · [官方 OAuth 文档](https://github.com/bangumi/api/blob/master/docs-raw/How-to-Auth.md)

| 操作 | 【一手实证】接口与约束 |
|---|---|
| **读取用户及收藏** | `GET /v0/me` 获取当前账号，`GET /v0/users/{username}/collections` 支持分页与过滤，单条收藏可用 `GET /v0/users/{username}/collections/{subject_id}` 读取。私有收藏受认证和可见性限制。 [官方接口定义](https://github.com/bangumi/api/blob/master/open-api/v0.yaml) |
| **创建或修改条目收藏** | `POST /v
...[详见本地分报告文件]...

---

=== CHANNEL: github_audit (GitHub API Second-Pass Repo Verifier) ===
## 二阶段核验：各路提及 GitHub 仓库的真实热度与维护状态
- **[mpv-player/mpv](https://github.com/mpv-player/mpv)** — 🔥 主流高热验证 (38349⭐, 今日活跃) · 最近推送: `2026-11-29` · `未归档` · Issues: 1201 · 简介：🎥 Command line media player
- **[Kometa-Team/Anime-IDs](https://github.com/Kometa-Team/Anime-IDs)** — 🧩 垂直小众活跃 (37⭐, 近6天活跃；需核实功能深度) · 最近推送: `2026-11-23` · `未归档` · Issues: 5 · 简介：Anime ID Conversions for Kometa
