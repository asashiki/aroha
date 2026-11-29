# 大调查（Deep Survey）聚合调研报告

- **调研主题**：mpv 动画画质 Shader 与补帧在 Apple Silicon Mac 上的现状调研(2025-2026)：1) Anime4K v4 各档 Restore CNN S/M/L/VL/UL、Soft 系列、Upscale CNN x2、Clamp_Highlights、GAN 系列的定位与推荐组合；2) ArtCNN (Artoriuz/ArtCNN) C4F16/C4F32 及 DS/DN 变体、R 系列，与 Anime4K、FSRCNNX、RAVU(ravu_zoom/ravu_lite)、nnedi3、Kraken、CfL/KrigBilateral 色度重建的画质与性能对比；3) mpv gpu-next/libplacebo 缩放器 ewa_lanczos / ewa_lanczossharp / spline36 / mitchell / antiring / sigmoid-upscaling / deband 参数的效果；4) Apple Silicon (M1-M5) 上这些 shader 的实测 ms 耗时、MoltenVK/macvk 性能问题；5) Mac 上 RIFE 补帧方案：VapourSynth+CoreML RIFE、cinemore/rife-metal、vs-mlrt、SVP for Mac、Practical-RIFE 4.25-lite 的实时性能与 24->48/60fps cadence 问题；6) 动画补帧伪影（一拍二/一拍三、场景切换检测）。请给出 X/Reddit/doom9/GitHub issue 中的实测数据来源。
- **档位模式**：`deep` · **生成时间**：2026-11-29 22:57:21
- **本地完整归档目录**：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-mpv-shader-apple-silicon-mac-c018a1`

## 通道执行与容错状态
- ✅ **hn** (Hacker News Algolia Official Index (Points + Comments Calibration)) — 成功，耗时 8.24s（HN 帖子 24 条 / 评论 12 条） · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-mpv-shader-apple-silicon-mac-c018a1/channels/hn.md`
- ✅ **github** (GitHub Official Search & REST API (gh CLI)) — 成功，耗时 21.84s（仓库 3 个 / Issue 7 条） · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-mpv-shader-apple-silicon-mac-c018a1/channels/github.md`
- ✅ **agy** (Google Antigravity Subscription (Google Search Grounding)) — 成功，耗时 134.42s · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-mpv-shader-apple-silicon-mac-c018a1/channels/agy.md`
- ✅ **grok** (xAI Grok Subscription (Server-side X Search + Web Search)) — 成功，耗时 208.45s（X 帖子链接 7 条） · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-mpv-shader-apple-silicon-mac-c018a1/channels/grok.md`
- ✅ **codex** (OpenAI ChatGPT Personal Subscription (Server-side web_search)) — 成功，耗时 291.5s（原生搜索 14 次） · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-mpv-shader-apple-silicon-mac-c018a1/channels/codex.md`
- ✅ **github_audit** (GitHub API Second-Pass Repo Verifier) — 成功，耗时 13.77s · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261129-225216-mpv-shader-apple-silicon-mac-c018a1/channels/github_audit.md`

---

## 各存活通道原始取证汇总（离线兜底拼接）

=== CHANNEL: hn (Hacker News Algolia Official Index (Points + Comments Calibration)) ===
# Hacker News 官方索引与社区热度校准
- 检索词组：`Clamp_Highlights`, `ravu_zoom`, `ravu_lite`
- 命中帖子：24 条；一线工程师评论摘录：12 条

## 一、HN 帖子与热度分级
- **[Show HN: I built a chess explorer that explains strategy instead of just stats](https://news.ycombinator.com/item?id=46707464)** — 🧩 小范围讨论 (14 pts · 5 评论) · 日期: `2026-01-21` · [原文链接](https://www.atlaschess.me/)
- **[Postgres for everything, does it work?](https://news.ycombinator.com/item?id=46398213)** — 🧩 小范围讨论 (11 pts · 5 评论) · 日期: `2025-12-27` · [原文链接](https://news.ycombinator.com/item?id=46398213)
- **[Ask HN: What real alternatives are there to Twitter?](https://news.ycombinator.com/item?id=36001581)** — 🧩 小范围讨论 (4 pts · 8 评论) · 日期: `2023-05-19` · [原文链接](https://news.ycombinator.com/item?id=36001581)
- **[Pol: Python one-liners: Awk-like one-liners for python](https://news.ycombinator.com/item?id=13959888)** — 🧩 小范围讨论 (13 pts · 0 评论) · 日期: `2017-03-26` · [原文链接](https://github.com/riolet/pol)
- **[Jobs to Noah Wyle: "You do look like me"](https://news.ycombinator.com/item?id=3089312)** — 🧩 小范围讨论 (9 pts · 1 评论) · 日期: `2011-10-09` · [原文链接](http://www.zdnet.com/blog/apple/jobs-to-noah-wyle-you-do-look-like-me-with-macworld-expo-gag-video/11332)
- **[Raku programming language is more complex than it can be](https://news.ycombinator.com/item?id=41470958)** — ⚠️ 极低热度 (2 pts · 2 评论；缺乏社区验证) · 日期: `2024-09-07` · [原文链接](https://news.ycombinator.com/item?id=41470958)
- **[Raku/Sparrow as alternative to sed/grep/Awk/Perl for data munging](https://news.ycombinator.com/item?id=43583960)** — ⚠️ 极低热度 (4 pts · 1 评论；缺乏社区验证) · 日期: `2025-04-04` · [原文链接](https://news.ycombinator.com/item?id=43583960)
- **[Show HN: ModelKit, Model Framework for Objective-C (iOS/Cocoa)](https://news.ycombinator.com/item?id=4755313)** — ⚠️ 极低热度 (3 pts · 1 评论；缺乏社区验证) · 日期: `2012-11-07` · [原文链接](https://news.ycombinator.com/item?id=4755313)
- **[Testing of K8s resources using Raku and Sparrow](https://news.ycombinator.com/item?id=28321812)** — ⚠️ 极低热度 (5 pts · 0 评论；缺乏社区验证) · 日期: `2021-08-26` · [原文链接](https://news.ycombinator.com/item?id=28321812)
- **[Highlights from Matt Mullenweg's Spiciest Word Camp Presentation, WordCamp US 24](https://news.ycombinator.com/item?id=41641986)** — ⚠️ 极低热度 (4 pts · 0 评论；缺乏社区验证) · 日期: `2024-09-24` · [原文链接](https://wptavern.com/highlights-from-matt-mullenwegs-spiciest-word-camp-presentation-at-wordcamp-us-2024)
- **[Zoom in into strings using Raku regular expressions and Sparrow Task Check DSL](https://news.ycombinator.com/item?id=43355120)** — ⚠️ 极低热度 (4 pts · 0 评论；缺乏社区验证) · 日期: `2025-03-13` · [原文链接](https://news.ycombinator.com/item?id=43355120)
- **[Sozi – A zooming presentation editor and player](https://news.ycombinator.com/item?id=22710910)** — ⚠️ 极低热度 (4 pts · 0 评论；缺乏社区验证) · 日期: `2020-03-28` · [原文链接](https://sozi.baierouge.fr/)

## 二、HN 评论区实战反馈摘录
- **@sysrpl** (`2022-09-11`, 讨论串《Rendering my (billiard) balls in a fragment shader》, [链接](https://news.ycombinator.com/item?id=32797720))：With a good phong it's all about the dot products and specular highlight (if you using highlights). Make sure you clamp the dot products and give yourself a minimum ambient light value of around 0.15 to 0.2.
- **@Alupis** (`2026-01-08`, 讨论串《Iran Protest Map》, [链接](https://news.ycombinator.com/item?id=46548026))：Unfortunately we've seen protests like this before in Iran (perhaps not this widespread, however). Shouting in the streets won't end the regime. The regime will either just wait it out, or clamp down with violence. The people will need to take more direct action if they hope for any change to come out of this - which u
- **@sans_souse** (`2024-11-28`, 讨论串《QwQ: Alibaba's O1-like reasoning LLM》, [链接](https://news.ycombinator.com/item?id=42263120))：Impressive. * > User: is ai something that can be secured? because no matter the safety measures put in place (a) at some point, the ai's associated uses become hindered by the security, and (b) the scenario will always exist where person implements AI into physical weaponry without any need to even mention their inten
- **@awb** (`2022-01-12`, 讨论串《Scientists believed Covid leaked from Wuhan lab, but feared debate could hurt》, [链接](https://news.ycombinator.com/item?id=29902732))：A quick reminder of what scientists said in early 2020: https://www.theguardian.com/world/2020/apr/28/how-did-the-co... > “we really don’t know” how accurate the origin story is, she says: “There’s some sort of connection [to the Wuhan market] and there were people exposed to the market that were infected.” > Baker say
- **@dredmorbius** (`2014-05-10`, 讨论串《Wayback Machine Hits 400,000,000,000》, [链接](https://news.ycombinator.com/item?id=7724469))：I'd like to rave about an underappreciated but absolutely brilliant piece of the Internet Archive's infrastructure: its book reader (called, I gather, "BookReader"). TIA includes copious media archives including video, audio, and books. The latter are based on full-image scans and can be read online. I generally dislik
- **@jawns** (`2014-01-23`, 讨论串《Nokia posts disappointing Lumia sales》, [链接](https://news.ycombinator.com/item?id=7108413))：I was seriously considering getting a Lumia 1020 purely because of the camera, which gets rave reviews everywhere. I was even willing to abandon Android and put up with the Windows OS. But unfortunately, to buy it unlocked would cost $600, and the only carrier that was subsidizing it was AT&T, which I have sworn off. I
- **@ravi_jobkaster** (`2013-05-11`, 讨论串《Ask HN: Review my startup, JobKaster.com》, [链接](https://news.ycombinator.com/item?id=5691705))：Hi Daniel: The sidebar is sorted by distance from your current location. Also, feel free to pan and zoom the map to your location of interest -- the jobs will auto-magically appear!
- **@bosky101** (`2007-09-13`, 讨论串《Where are the Indian hackers?》, [链接](https://news.ycombinator.com/item?id=54301))：About indian hackers... ohh they're out there all right... they're out there. indian cities like chennai ,bangalore,bombay ,pune and delhi have really making the most of the unconference,hacker &#38; silicon valley culture that's slowly building up. There have always been examples of startups with a combination of desi

---

=== CHANNEL: github (GitHub Official Search & REST API (gh CLI)) ===
# GitHub 官方索引与热度校准报告
- 检索词组：`Clamp_Highlights`, `ravu_zoom`, `ravu_lite`, `mpv Shader Apple Silicon`
- 命中去重仓库数：3；高讨论度 Issues 数：7

## 一、仓库热度与维护健康度分级（客观 API 指标）
- **[Artoriuz/ArtCNN](https://github.com/Artoriuz/ArtCNN)** — ✅ 成熟活跃方案 (395⭐, 近37天活跃) · `GLSL` · Forks: 9 · 最近推送: `2026-10-22` · `未归档`
  - 简介：Simple CNNs aimed at anime content
- **[cinemore/rife-metal](https://github.com/cinemore/rife-metal)** — ⚠️ 极冷门未验证 (3⭐, 近33天活跃；星数过低，警惕玩具项目或效果不佳) · `Swift` · Forks: 0 · 最近推送: `2026-10-27` · `未归档`
  - 简介：A clean SwiftPM Native Apple Silicon RIFE frame interpolation with a macOS CLI
- **[yaroslav941505/YKOak2026](https://github.com/yaroslav941505/YKOak2026)** — ⚠️ 极冷门未验证 (0⭐, 近139天活跃；星数过低，警惕玩具项目或效果不佳) · Forks: 0 · 最近推送: `2026-07-12` · `未归档`
  - 简介：<!DOCTYPE html> <html lang="en"> <head>   <meta charset="UTF-8" />   <meta name="viewport" content="width=device-width, initial-scale=1.0" />   <title>YKcoffee table</title>   <meta name="description" content="YKcoffee t

## 二、高讨论度 GitHub Issues（真实踩坑与社区反馈）
- [mpv-player/mpv: GPU usage with user shaders increased from ~55% to ~90% with 20230820 Shinchiro build](https://github.com/mpv-player/mpv/issues/12227) (评论数: 7, 状态: closed)
- [superuser404notfound/AetherEngine: Opt-in line-art scaler for animation (Anime4K-style Metal shaders) to cover 1080p and 10-bit SDR in the upscale stage](https://github.com/superuser404notfound/AetherEngine/issues/1039) (评论数: 6, 状态: open)
- [mpv-player/mpv: vo=gpu: GLES shader header uses mediump sampler2D, causing a strong green cast with CNN user shaders (Anime4K) on NVIDIA](https://github.com/mpv-player/mpv/issues/18566) (评论数: 3, 状态: closed)
- [Blinue/Magpie: Adding  Anime4K_Clamp_Highlights.glsl](https://github.com/Blinue/Magpie/issues/631) (评论数: 2, 状态: closed)
- [Predidit/KazumiRules: 建議增加輕量 Anime4K 修復檔](https://github.com/Predidit/KazumiRules/issues/208) (评论数: 1, 状态: open)
- [Blinue/Magpie: Anime4K_Upscale与RAVU_Zoom_R3搭配使用时，放大的图像会出现条纹](https://github.com/Blinue/Magpie/issues/516) (评论数: 7, 状态: closed)
- [bjin/mpv-prescalers: scale = bilinear (rgb) query](https://github.com/bjin/mpv-prescalers/issues/40) (评论数: 2, 状态: closed)

---

=== CHANNEL: agy (Google Antigravity Subscription (Google Search Grounding)) ===
以下是基于 Google 全网检索（共 5 轮并发检索）整理的 **mpv 动画画质 Shader 与补帧在 Apple Silicon Mac 上的现状取证报告（2025–2026）**。

> **检索范围与诚实边界说明**：本报告汇总自 Google Grounding 检索到的 Reddit（`r/mpv`、`r/anime`）、Doom9、GitHub/GitHub Pages 文档及社区配置指南。凡本轮广度检索未命中精确一手实测数据或特定子版本（如 M5 芯片实测、`cinemore/rife-metal` 具体耗时、`ArtCNN` DS/DN/R 细分变体权重对比等）的条目，均已明确标注“本轮广度检索未获取一手数值”，建议交由 GitHub/一手仓库检索链路补充核验。

---

## 一、Anime4K v4 与主流超分/色度 Shader 定位与对比

### 1. Anime4K v4 架构定位与推荐用法
* **核心定位**：面向 2D 动画的轻量级 GLSL 实时着色器管线（Modes A–D），主打低开销下的线条修复、去噪与锐化，在核显/基础款芯片上极快（[libhunt.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFT66WSQAcNaGJ5lhdcaoSSUnvkFcvCQdK_25Ju2fELpDOqt-fK7xL08Durbar-ar8_9bLbPpNxUb5_yeKALtuOyGNBM-DauZqP_qZp8DlbvkrtGBNVAbwFGePPop1yu-kVAs7u)、[reddit.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHZ7_0oIFHpKlORLq_9X8urGUKDPQgSs10doSj5kvx9pSqxhpUNpbpv-omDk8ro3oUMmVs1kzqwPJQrl9eYMl2zz-x8ASQfHSddsmx-556RrecHV2jRHFGQhTzGj4QxARUpVj6_FO6zyq1Pxg6UYE-_dxirTrLodUXfGTWz3ECyzRhn31tBN80gerv1cJ_4Z5RPQzLPtVk4qQ==)）。
* **Restore CNN 系列（S/M 等）**：专门用于修复低码率、DVD/压制劣化、模糊或压缩块严重的片源，重建干净线条的同时尽量保留原纹理（[reddit.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHZ7_0oIFHpKlORLq_9X8urGUKDPQgSs10doSj5kvx9pSqxhpUNpbpv-omDk8ro3oUMmVs1kzqwPJQrl9eYMl2zz-x8ASQfHSddsmx-556RrecHV2jRHFGQhTzGj4QxARUpVj6_FO6zyq1Pxg6UYE-_dxirTrLodUXfGTWz3ECyzRhn31tBN80gerv1cJ_4Z5RPQzLPtVk4qQ==)）。
* **Soft / GAN 变体**：社区与分支中偏向更柔和、自然、低“数码锐化感”的风格化取向；但若在高质量 1080p/4K 原盘上全局叠加完整 Anime4K 链路，普遍会被反馈出现**过度锐化、“塑料感”、线条变细或涂抹电影感细节**的问题（[github.io](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQEko8NaeqZi2a3gdhN1LNdgf8Ic1kqUFvhoHUhyldHdzCEMS-5MuCEjsXQpFmSWJ3EdpQBEKwZgUQ59arwbzRd8mUXiSnU-Sngv4LiA9GE9_cks6BAKz5DQv4GWiEG3iajtPg==)、[github.io](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHkuY3StlB31_xoi-SAkMDxTXLKEaaTq5v1rW1l_2CdO9CUvkM4iITJavftxSfD84NAhcvNcRC2tEXRSHEH7FmO-ZP4kr6fpUh-uJMaB7BPn2xp55YIRav2OU4TvKPeBrq-_vRQ4u1PJsAF)）。
* *注：`Clamp_Highlights`、`Restore_CNN_L/VL/UL` 与 `Upscale_CNN_x2` 的具体官方管线组合表在本轮广度检索摘要中未展开，需直接读取 Anime4K GitHub Wiki 核对。*

### 2. ArtCNN vs Anime4K vs FSRCNNX vs RAVU/NNEDI3 vs CfL/KrigBilateral

| Shader 家族 | 核心训练/原理 | 主要适用场景 | 优势 | 劣势 / 性能开销 | 来源 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **ArtCNN (`C4F16` / `C4F32`)** | Artoriuz 制作，基于 **Manga109** 数据集训练 | 现代 2D 动画 / 线条艺术主力超分 | **2025–2026 社区动画超分首选**：线条拓扑理解极佳、振铃极低、纹理还原忠实；`C4F32` 精度高于 `C4F16` | Shader 编译时间较长，`C4F32` GPU 负载明显高于轻量方案 | [doom9.org](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQE8Gg2srW7XOCCfrzkrUXNcP_brmwQyEa_eSEqh0bZ3kEiMp53bFDzLDitBAPL6PGb0gHityjGDsbGKcSEZ1LaUsRpfiXV1XVRb-izSod_bV8xb0uRt7zJrg7S1LrBQ9qrpdzI4Zw==)、[frameplayer.app](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGZUt8MYY9favCUZX2NR9VHJAPAm_OLfy8Trkvt9cqprvmXIbVQnT7nOBRgaI7r59kJDvRqp-tORfvY7lgXXlV8cxgaVOlCW3Lttv4EKFL16cP1FbsJxQw=) |
| **Anime4K v4** | 轻量 CNN + 线条修复/去噪管线 | 低码率/低分辨率 SD 动画抢救、低算力设备 | 极快，老旧 DVD/压制片源去块与修线效果显著 | 全局开启易过锐/油画感，高画质片源反伤细节 | [github.io](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQEko8NaeqZi2a3gdhN1LNdgf8Ic1kqUFvhoHUhyldHdzCEMS-5MuCEjsXQpFmSWJ3EdpQBEKwZgUQ59arwbzRd8mUXiSnU-Sngv4LiA9GE9_cks6BAKz5DQv4GWiEG3iajtPg==)、[reddit.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHZ7_0oIFHpKlORLq_9X8urGUKDPQgSs10doSj5kvx9pSqxhpUNpbpv-omDk8ro3oUMmVs1kzqwPJQrl9eYMl2zz-x8ASQfHSddsmx-556RrecHV2jRHFGQhTzGj4QxARUpVj6_FO6zyq1Pxg6UYE-_dxirTrLodUXfGTWz3ECyzRhn31tBN80gerv1cJ_4Z5RPQzLPtVk4qQ==) |
| **FSRCNNX** | 通用超分 CNN（igv 优化版） | 实拍与动画混合片源 | 通用性稳健，几何边缘表现均衡 | 相比 ArtCNN 在纯 2D 动画线条上略显柔和 | [reddit.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFmDwFT4oAgZuIK4nEnj7nGZh4-TphBVuTN6gFdX3ZQXcHtr7IPM3Ui8jdU-wsFYwN2m_p8Jvhp9AeR_pf4K7EsKHHbEjyLgpgTW9AVi0VMqY1dZXkcOyIv06gJ5AvWYaBmRYN_Ak5XvYmTGteoCs1dXpd1TlV4DeYTBOIhYEMEecap0-K9y6uWMY0qJtDtT5FVLT4z2C9-)、[doom9.org](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQE8Gg2srW7XOCCfrzkrUXNcP_brmwQyEa_eSEqh0bZ3kEiMp53bFDzLDitBAPL6PGb0gHityjGDsbGKcSEZ1LaUsRpfiXV1XVRb-izSod_bV8xb0uRt7zJrg7S1LrBQ9qrpdzI4Zw==) |
| **RAVU / NNEDI3** | 轻量神经网络（RAVU-R3/R4）/ 传统高精度插值（NNEDI3） | 传统高保真/通用放大 | NNEDI3 传统画质极纯净；RAVU 曾是 NNEDI3 的轻量替代 | NNEDI3 开销极大、延迟高；RAVU 在动画场景已普遍被 ArtCNN 超越 | [github.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQECFIr0HpMybWxmMqST5i8boc2ov-uQzFgfUVrzD_HR3pF5fC__yJL3WCWt57UmqNPAsk94jr9TvhcJLz99qBwGjL1N4As0uAeNp98O2nyQkphhRGQMK-ClupZovYXFvWV9CC56fi74LnphhfLh_Ale8GVcq53vhrmW7nuaTRKoX_lFU0h9g7LM)、[github.io](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQEko8NaeqZi2a3gdhN1LNdgf8Ic1kqUFvhoHUhyldHdzCEMS-5MuCEjsXQpFmSWJ3EdpQBEKwZgUQ59arwbzRd8mUXiSnU-Sngv4LiA9GE9_cks6BAKz5DQv4GWiEG3iajtPg==) |
| **KrigBilateral / CfL** | 亮度引导双边滤波 / Chroma-from-Luma | 4:2:0 色度重建（通用） | 消除高对比动画线条边缘的色边与渗色，几乎成为高画质配置标配 | 中等 GPU 开销 | [github.io](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQEko8NaeqZi2a3gdhN1LNdgf8Ic1kqUFvhoHUhyldHdzCEMS-5MuCEjsXQpFmSWJ3EdpQBEKwZgUQ59arwbzRd8mUXiSnU-Sngv4LiA9GE9_cks6BAKz5DQv4GWiEG3iajtPg==) |

* **2025–2026 社区共识分层策略**：主流配置（如 `mpv-anime-build` 等）已不再全局挂载完整 Anime4K，而是改为 **色度用 KrigBilateral（或 CfL） + 高清动画主力用 ArtCNN（`C4F32`/`C4F16`）或 FSRCNNX + 仅对劣化 SD 片源按需触发轻量 `Anime4K_Restore_CNN_S/M`**（[github.io](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQEko8NaeqZi2a3gdhN1LNdgf8Ic1kqUFvhoHUhyldHdzCEMS-5MuCEjsXQpFmSWJ3EdpQBEKwZgUQ59arwbzRd8mUXiSnU-Sngv4LiA9GE9_cks6BAKz5DQv4GWiEG3iajtPg==)、[github.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFc6oHlUYla7xFSvXoOS5VzpgDgxxnJFzs2eOzNN9pI1dlzdGIAGJItDh1j55pM97pkOrtFjMCwCsKfjc4NgWF9bnhXtHzNgWDGALBBv7094fUVHqYZjO3GhSzcldAjmYqs8A==)、[doom9.org](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHhrYsrcwRWw-A2PDP4urE0NY5oM9LOGyzjdz3qbm4lwhCYWjbb2N1s0REm9PFJskHY8J_fnleEIp5ZTsF6f13r44NCCuf0ujrjyadIF8rTiAZ7wS33Mb0Eitq0pjMcJGWlt8VEC5w=)）。
* *注：`ArtCNN` 的 DS/DN/R 系列变体及 `Kraken` 在本轮广度检索中未命中详细对比文档，需后续查 `Artoriuz/ArtCNN` 仓库 README 核实。*

---

## 二、mpv `gpu-next` / `libplacebo` 缩放器与核心参数效果

`vo=gpu-next` 底层由 `libplacebo` 驱动，在现代色彩管理、HDR 映射、缩放器精度与去色带管线上全面取代老旧 `vo=gpu`（[reddit.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQG8J0D85rIk3E_7GJMEApmFSWjBypAEuOKrRH560B20rwTU3Ys-zl3SYsd8A1sQJsxck2SDXWx1F9Fye6K9_f7sd7o_m6X02Q3f44a2LfHeNZZ_7lXO9oP5MwagSvz7SWtZ3oOjY8PAxTA1m2Mmj3GBuKW9HcPnz5lzhi0or0Zm33ZoT_727fTqeemKlg_rDdgdqQ==)、[reddit.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFxZCUaGymfcyVThbEMgdBcdxtg10yQLj2fM78_8eK4i9Vqz5o5VfZmbibCBbELHF5BTMOqDDubaHE2wjcybr-2pays2rA3iEw7jIp9ZwSmHhjVTJEOa9gbAWbfTKMC9ULlNiWEkEd4hgwIbMVwFLGXMEDPc7lmDyiaeGqgVG-WTQDc00PaNJPrPQ44s8V0a2VqFIA=)）：

* **缩放器选择**：
  * **`ewa_lanczos` / `ewa_lanczossharp`**：椭圆加权平均 Lanczos，亮度放大线条锐利干净，适合高质量动画/HD 内容，但 GPU 负载高于传统可分离滤波器。
  * **`spline36`**：锐度与干净度兼顾，常用于色度缩放（`cscale`）或中端性能预算下的主放大器。
  * **`mitchell`**：边缘更柔和、无明显振铃，社区普遍推荐作为缩小滤波器（`dscale=mitchell`）。
* **去振铃与线性光放大**：
  * **`scale-antiring` / `dscale-antiring`（推荐约 `0.7–0.8`）**：强力抑制 Lanczos/Spline 在高对比度动画黑线周围产生的白边/黑边振铃（halo）。
  * **`sigmoid-upscaling=yes`**：在线性光感知空间执行放大，避免常规 gamma 空间放大带来的生硬边缘与振铃。
* **去色带（`deband`）**：
  * 动画天空、渐变背景极易出现 8-bit 压制色带，mpv 内置去色带几乎是必选项。社区常用甜点配置：`deband=yes`、`deband-iterations=2`、`deband-threshold=35`、`deband-range=20`、`deband-grain=5`（[wordpress.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFJN4l0ORWOlrJK_uJyTSgS4wQwQ8IQHb2fqEtxITpMJw6n63L8gUuNSpWjKkpeG9ffUkvLEn_Kkobbp96YkbQfglWp17qzIZ5q980FiX2_ffYlR6xOMtk4GaDgoMcMzJORnZmcgWbelD207PcWfuFF)、[kohana.fi](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHs7e2VKu7bv1yo07MO4NRRt6eh5jGuOEy_wsde9a85BgPzXmCUfoJtFHRMa2gtpIHkb_TQuAobx5aQRyZohLywvIP6bpQQEV2_2Vt3-Clo1QDvxd3wzEuwfiAQEw==)）。

---

## 三、Apple Silicon（M1–M4）实测耗时与图形后端（MoltenVK / macvk）现状

### 1. macOS 图形后端演进与坑点
* **OpenGL（已过时）**：在 Apple Silicon 上驱动开销大、性能差，已不推荐使用（[mikeconnelly.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQG760aqlVJOhbHpHieCRlgWNSdo4OKNVCJCJXr0F2SOKgDFa0f15TlpRDSDGpocQ7wQ-iSXIL2Ul8XBx_qWTMZRQIcZKGze_l61hT-VcG6nNgbSdhMrsVZsONS5FuGCD6e6QAt11w==)）。
* **MoltenVK（Vulkan-on-Metal）与 KosmicKrisp/Mesa**：mpv `gpu-next` 在 macOS 上依赖 Vulkan 转译层（MoltenVK）调用 Metal；MoltenVK 作为转译层会引入一定的 Shader 执行与转换开销（ms 略高于原生 API）（[libhunt.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQG1kngN--cD7ptEo3JofoXTpYZ5xQBmSBRBrlaNsTLgWlwcQkL_fbG1QxH3l2q3SKqswac5Ytvqe8gSH83ZiPGLPY9gn-O2xxmPNh2PIMawfkeIsxAuJ6A6BZ8hiHyLDG6gjOzGwlCGMI2OVjxCHtH2kaHQwmiJ)、[renderwave.io](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGW1sN2TUN1g5i4Ar0107hgMZTWM9AjJrR-lf4IeeoNHzQFEgmpo4RDHO0LHPuWtWutnlM5RUxFnnynNr5rxh9Tr9Dp2_MV-RkS-8Skg6UG513lgKS3xJKvXQ==)）。社区也在关注 Mesa 新兴的 **KosmicKrisp**（Vulkan-on-Metal 驱动）在 Apple Silicon 上的进展（[reddit.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQH2cN6zYiKfClx4c0col4QvpoTl_GL7hhJAV4K3mojZb0G8-TttApA_8APt_zOHDBcR6_7REuGyiilnLdbVmhcR_UoBhseuaSNnB8qvKaxqz90vWStTfdOusOPeFXW1TExuDakzCvSpp4q36fsHQZ2Yz9OXnQGiWlNnBaV1oG1ebh2OSIbs_2LFU4ytQ_NpME4aX_TAAw==)、[lunarg.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGdQxoRrOFToOmY2v3uEbG9-RWdpbwQecc36fN2IF5EemDPZPpMKfCL1yaRaBlBWvkbjJJlIIO2l-6O1WrhKAGM-JKATSUugr6FUiepXFB7ABjBGPe2Av1AXwpYPYXgXDhEHm2NjNqskSTVYDQ0a3ExFk5m)）。
* **核查提示**：部分社区文章将 `gpu-next` 误写为原生 `gpu-api=metal`（实际上 `libplacebo` 主线在 macOS 上走的是 Vulkan/MoltenVK 路径即 `macvk`），配置时需以实际 mpv 构建版本支持的 `gpu-context=macvk` 为准（[github.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQEHTbRJxC0HAuHhyF8ijKdyRP2PMy3SI3IBZicMo-v4FmooyDqH7g2mVHLeywRVu04-jgSpemhZwwql63j11MdPxXASxsfARTVmcLPr1ed9hUKIswxp5HOIxWlylGvV_Tz1fkk8kixfxfK_iDiogdB5xA==)、[github.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHNCj_-sFLMcCqdO0GlNOhR66oeShRgYq_JpYRWfasDtH1hAw4uax2Eekn_uOa5HGO5n90IpYVVhP5Dj1TrOZQDFSvktkbtkqBA3toWLnmnKdBpEf8XutxmyMf3Cb9RI35umiiJF611zdUjR54_pbcqYXxljzdvp8Lvz_iobHuw7YYrdQ==)）。

### 2. Apple Silicon 芯片分级与帧渲染耗时参考（1080p → 4K）
24fps 视频单帧预算约 **41.6 ms**，60fps 约 **16.6 ms**。根据社区基准汇总（[github.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHFep3SxqI475VZXk9LIhbEkmU20U07rVg-QbyT7yO_AB0LdPiMjr-9BsDTlTZ-IiaKCGxRTMSI6StcmA-cJHp3O9_kbER6vmj7j5wl-3moBwaqF8D9-ltKBW7I0kAiWosHcp-8O6aNX3yFtsEbnZMyJ4KmxPlk5XBAAFSGiAfGLATOxQX6QD0=)、[github.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHbpHCnmvMH79gnNsDji5vtNZEqhUxKZpTUoqMVLpYq06tuKLCSqopXAY_D9dowMhx7ZeBFChpq8rY1Di27r8zD6SCiKy_k3YUE2gMMcUtKv_rc-Q7TOtYXDmVojhWdeRc6aMzhRA==)、[github.io](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGCSo-mNNkuFwUFrkGKsjio2WS5i5r_NL98mKNoite9PmbKebvicwIH5f5oR-R_Z69mzF_Lkvf3jdNlA7gJ_pDu-OKo5nNyctwUbuuCy9lvjiXnQBGaD9DL7b7CYeVtg7t3Ow==)）：

| Shader 配置 | 相对负载 | M1/M2 基础款估算耗时 | M1–M4 Pro/Max/Ultra 估算耗时 |
| :--- | :--- | :--- | :--- |
| **Anime4K 轻量档（Mode A/B/C Soft/Restore）** | 低–中 | **2 – 6 ms**（可稳跑 60fps） | **< 2 ms** |
| **ArtCNN（标准档）** | 中–高 | **8 – 18 ms**（24fps 轻松，60fps 边缘吃紧） | **3 – 7 ms** |
| **FSRCNNX** | 高 | **12 – 25 ms**（4K 目标下 60fps 压力大） | **4 – 9 ms** |
| **Anime4K 完整重型管线（v4 全链）** | 极高 | **15 – 30+ ms**（60fps 易掉帧，仅适合 24/30fps） | **5 – 12 ms** |

* **结论**：基础款 M1–M4 在 24fps 动画下可流畅运行轻量 Anime4K 或标准 ArtCNN；**Pro/Max/Ultra** 凭借更高 GPU 核心数与内存带宽，即便叠加 **ArtCNN + KrigBilateral** 通常也能控制在 **5–8 ms** 以内。*（注：M5 芯片实测数据在本轮广度检索中尚未命中公开基准。）*

---

## 四、Mac 上 RIFE 实时补帧生态与 24→48/60fps Cadence 问题

### 1. 主流技术栈与小众方案现状
* **VapourSynth + `vs-mlrt`（CoreML / `vsort-coreml`）+ mpv**：目前 macOS Apple Silicon 上最主流的开源实时 RIFE 路线。通过 Homebrew 安装 `mpv` 与 `vapoursynth`，利用 `vs-mlrt` 的 CoreML 后端直接调用 Apple GPU/ANE 执行 RIFE 模型，再由 mpv 加载 `.vpy` 滤镜脚本实时输出（[github.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQF7G-gmYzWmNM6v15vaKAHZC5ojnewyQo8CHrn-dfpye6nsObk2_ITMCPdejuHBcKPsZl-lcJJgPw2fIbmHUVcW-sXgstGsUFCqtM_XCe1CIB6AhboOGPXuyQ2nEuOu)、[brew.sh](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGKLpct8FRxRUXxNrQZd7LsAm_BrvNac-QOAk025nn8ccxMzQgqbJltT34cb8caorOkL2SgipWvGcn1HmzdsxifzQv0VCRSOc0MLErtOexsgvUvOUlkA8mS1l4=)、[reddit.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQH1HXycwqJnSS0a6qC8cE5145ePlbuP7vkEp3lyP9zes7hg4y3_o5lClUqt8UmxuBfMKHv3fIv-YvmSxz8l6XZlg6hmNz4rXyG7BMza6WytkmZPccV03CsDP-y5331wt2XeeXJzhLBrNLpub2K_zzyktWlPAf3hymS0FFZ1ZmqYMOze3-LX8P1bwQQ1zJFcbT9SIq1p)）。
* **SVP（SmoothVideo Project）for Mac**：商业化一站式方案，深度集成 mpv + VapourSynth，开箱即用程度最高，但属闭源付费生态（[svp-team.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQE_L7BIGzkQ31NHepK6Q83Z1ccS1C43KPaDRVm7LME0cujhEO_yR7rzlwcxdG5An9NJJ5DkXVT34ZZJtB3TlkgB8TRbLRS1cps2jI1zytoH38XG4osbIZRTHmZidUYl)、[svp-team.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGDXS3_n7IbmujhfsMhRBe75qWQsMtWyeUjpnff_HC9LbjBt-C5mxOJ8WWnZsGqhXp7j4uimrlFfW61kPKWxbbVPKpWJT2_A8yRyAJISbPIpdjAtmKqSeZwoP_7SLIVigqGMyky4m-4H8Nt)）。
* **实测性能边界**：在 Apple Silicon 上跑实时 60fps RIFE 通常需将源分辨率限制在 **1080p–1440p**（视 Base/Pro/Max 芯片档位而定），否则极易出现掉帧与音画不同步。
* *注：`cinemore/rife-metal` 与 `Practical-RIFE 4.25-lite` 的具体帧率实测与维护活跃度在本轮广度检索中未命中直接仓库数据，建议由 GitHub 专员直接核查。*

### 2. 24fps → 48fps vs 60fps 的 Cadence（节奏）问题
* **24 → 48fps（整数 2x 倍频）**：算力需求更低且数学上最稳定——每两帧原画之间仅在时间中点 `t=0.5` 生成 1 个中间帧，与 48Hz/96Hz（如 ProMotion 96Hz 或外接 VRR 屏）天然对齐，无时间步长抖动。
* **24 → 60fps（非整数 2.5x 倍频）**：在 60Hz 固定刷新率屏幕上需进行非均匀时间戳插值（或类似 3:2 pulldown 的节奏分布），对 RIFE 任意时间戳光流估算精度要求更高；若光流不准或帧生成超时，极易产生比原片更明显的“肥皂剧感”与节奏卡顿（judder）。

---

## 五、动画补帧伪影：一拍二/一拍三与场景切换检测

社区（Doom9、`r/mpv`、`r/anime`）普遍认为：**AI 补帧用于传统 2D 动画目前仍无“银弹”**（[reddit.com](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQG0ni6nwXjaJqQznvwNnZlZ5y7b21RJjuJ8d6FvZ9lV8p9d1euvdIjO2wbyTFt8FdnafjZpug-1oljb3EjqQOs0cEE27gA4fdTLwEj4tYpmVLAeZUaWByY5nR2TJCXEQbGCsWD_7i4alEQfsgK5jUJedoADsItHb845RX3A8dxSNwVMWIcIiRWdGJtCnPXrEtWlN9IpEmM=)）：

1. **一拍二（on twos，12fps）/ 一拍三（on threes，8fps）抽帧冲突**：
   * 动画并非恒定 24fps 运动，大量静止/慢动作镜头通过重复帧填充 24fps 容器。RIFE 假设每帧都是连续均匀运动，遇到重复帧与下一张原画跳变时，会强行“脑补
...[详见本地分报告文件]...

---

=== CHANNEL: grok (xAI Grok Subscription (Server-side X Search + Web Search)) ===
我先从 X 上的一手实测和近期社区讨论入手，核对 Anime4K、ArtCNN 和 Mac 上 RIFE 补帧的真实口碑。

第一轮里 X 上几乎没有硬核 shader 实测帖，热度集中在播放器皮肤和泛 AI 工具。我接着查 GitHub、doom9 和更窄的补帧关键词。

X 上几乎没有可复核的 Apple Silicon 画质 shader / RIFE 实测帖。能当证据的耗时和口碑都在 GitHub、作者博客、Reddit 和 SVP 文档里。2025–2026 的实战共识是：干净片源用 ArtCNN C4F16（或算力够再上 C4F32），烂番才上 Anime4K Mode A/B；Mac 上 mpv 走 MoltenVK，比原生 Metal 慢约一倍。RIFE 在 M 系列上做 1080p 实时 24→48 仍不成立。

## 舆论热度

最新检索里，`ArtCNN`、`ewa_lanczos`、`rife-metal`、`KrigBilateral`、`vs-mlrt` 在 X 上没有开发者实测串。`RIFE` 被英语单词 “rife” 和同名账号淹没。

仅有的相关帖：

| 帖子 | 作者 / 日期 | 互动 | 性质 |
|---|---|---|---|
| [2126593379152855527](https://x.com/Code_XS/status/2126593379152855527) | 王晓水 @Code_XS，2026-11-28 | 3 赞 / 126 浏览 | 推广。声称「单帧不到 3 ms、清晰度肉眼翻倍、核显零延迟 4K」。与下面 M3 Max 实测冲突 |
| [2126593448707027088](https://x.com/Code_XS/status/2126593448707027088) | 同上，评论 | 1 赞 | 只贴了 Anime4K 仓库 |
| [2125135121833775340](https://x.com/kfukuda90/status/2125135121833775340) | Michael @kfukuda90，2026-11-24 | 5 赞 / 395 浏览 | hikari-mpv 皮肤推广，附带「自动 Anime4K」，无画质或耗时 |
| [2124437973936541715](https://x.com/0xGrug/status/2124437973936541715) 及 [回复](https://x.com/0xGrug/status/2124438302346314207)、[再回复](https://x.com/0xGrug/status/2124439200652996887) | Grug @0xGrug，2026-11-22 | 0–1 赞 | 唯一接近实战的自述：mpv `gpu-next` + VapourSynth RIFE「24→60」+ 自写切场 + ArtCNN + KrigBilateral，热键 Anime4K。自称因 SVP 授权改自己做。无机型、无 ms、无片源 |
| [2127037502724747644](https://x.com/0xnoonez/status/2127037502724747644) | noonez，2026-11-29 | 5 赞 / 159 浏览，引用帖 18 万浏览 | 17 个仓库清单文，Practical-RIFE 只是点名，无测试 |

真正在用的讨论在 [r/mpv](https://www.reddit.com/r/mpv/comments/1jmh0si/mpv_anime4k_quick_start/)（2025-03-29）：有人把 Anime4K 当成浪费 GPU，建议 ArtCNN；另一条明确写 Anime4K 会改画，应改用保细节的 ArtCNN。MPV Anime Build 帖里用户直接回复 “Artcnn please”，作者才把切换键排进下一版（[r/mpv，2026-01-09](https://www.reddit.com/r/mpv/comments/1q8f5ok/release_mpv_anime_build_v13_automated_anime4k/)）。

## 1. Anime4K v4 各档怎么用

官方定义在 [高级说明](https://github.com/bloc97/Anime4K/blob/master/md/GLSL_Instructions_Advanced.md) 和 [v4.0.1 发布说明](https://github.com/bloc97/Anime4K/releases)（Restore_Soft 五个尺寸，Light 被 Soft 取代；Restore_Moderate 改名为 Restore）。

| 组件 | 定位 |
|---|---|
| Restore CNN S/M/L/VL/UL | 放大前修线、压压缩脏和模糊。S→UL 只是网络大小，更大更慢，不是更锐的开关 |
| Restore_Soft | 对降采样振铃、锯齿更温和，锐度换干净。Mode B |
| Upscale CNN x2 | 假定画面已经修好，只做 ×2。Mode A 是 Restore → Upscale → Upscale |
| Upscale_Denoise CNN x2 | 放大同时降噪，官方写相对普通 Upscale 没有额外性能惩罚。Mode C |
| Clamp_Highlights | 链首统计，链尾夹高光，抑制过冲振铃。建议常开，拿掉只省一点点时间 |
| AutoDownscalePre x2/x4 | 屏幕吃不下 4× 时先缩，避免白做 |
| GAN（Upscale/Restore GAN） | v4.1 低分辨率实验，不在 A/B/C 默认模式里。会「画」出片源没有的纹理 |

默认模式：

- **A**：Restore → Upscale → Upscale。现代 1080p、模糊重的片。
- **B**：Restore_Soft → Upscale → Upscale。720p、1080p 被缩过、有降采样振铃。
- **C**：Upscale_Denoise → Upscale。重退化、或已经比较干净、不想先大修线。
- **A+A / B+B**：每步放大后再 Restore。观感更满，更慢，更容易振铃和色带。官方提醒同一尺寸不要叠两次。

Mac 官方档（[GLSL_Instructions_Mac.md](https://github.com/bloc97/Anime4K/blob/master/md/GLSL_Instructions_Mac.md)）：M1/M2 用 Fast，Restore **M** + Upscale **M**，第二次 Upscale 用 **S**。HQ 档用 **VL**，收尾 Upscale **M**。分隔符在 macOS 上是 `:` 不是 `;`。

[Frame Player，2026-10-26 更新](https://frameplayer.app/upscaling) 把 GAN 标成 “Strong：发明纹理”，CNN 标成 “还原已有边缘”。他们用相邻帧 PSNR 看时间稳定性（480p 胶片，帧间本来就有运动）：普通缩放 35.4 dB，ArtCNN 34.6，Anime4K GAN 33.9，前面再加 Restore GAN 则到 31.3。GAN 更抖。

[dyphire，2025-03-08，mpv-config#78](https://github.com/dyphire/mpv-config/discussions/78)：Anime4K 去压缩脏远强于 ArtCNN，适合 SD 和差的 WEB/BD；真 1080p 上会吃掉细线条，应改 ArtCNN 或 FSRCNNX。2022 年 [r/animepiracy 评测](https://www.reddit.com/r/animepiracy/comments/spbyhu/evaluating_the_effectiveness_of_anime4k_for/) 已把 A/B/AA 描述成偏破坏性的过度锐化；C 的 PSNR 更高，但观感更差、边缘发毛。

实用组合：

- 1080p BD → 4K、要保画：不要 Anime4K，用下一节的 ArtCNN。
- 1080p 发虚：`Clamp_Highlights + Restore_CNN_M + Upscale_CNN_x2_M`，软片改 Soft_M。
- 720p / 缩放过的 1080p：Mode B，M 或 L。VL 仅在大核 GPU 上给 24fps。
- 480p 脏源：Mode C 或 C+A，仍用 M，不要 UL/GAN 叠链。
- GAN x2 M 只留给 ≤720p、且接受「画出来的纹理」。

## 2. ArtCNN 与旧缩放器

[Artoriuz/ArtCNN](https://github.com/Artoriuz/ArtCNN/blob/main/README.md)：

| 模型 | 参数 | 形态 | 用途 |
|---|---|---|---|
| C4F16 | ~1.2 万 | GLSL | 实时轻量亮度 ×2 |
| C4F32 | ~4.8 万 | GLSL | 硬件够再用的实时档 |
| R8F64 | ~92.6 万 | 仅 ONNX | 离线 |
| R16F96 | ~400 万 | 仅 ONNX | 离线最高质量 |

后缀：无后缀是中性亮度加倍；**DS** 降噪加轻度锐化（WEB 更合适）；**DN** 降噪并变软；**Chroma** 给 4:2:0 BT.709，且色度要先双线性放大。GLSL 目录现有 C4F16/C4F32 的原版、DS、DN，没有 R 系列 shader。

[Artoriuz 2026-01-18 的数学评测](https://artoriuz.github.io/blog/mpv_upscaling.html)（亮度加倍，归一化均值 1.0 为最好）：ArtCNN_C4F32 = 1.000（PSNR 43.47），C4F16 = 0.952（42.68），ravu-zoom-ar-r3 = 0.731，ravu-lite-ar-r4 = 0.731，ravu-lite-ar-r2 ≈ 0.69，lanczos = 0.39，polar/ewa lanczossharp = 0.32。色度：ArtCNN_C4F32_Chroma 1.000（PSNR 43.68）> CfL 0.832 > CfL_lite 0.810 > KrigBilateral 0.717。

这是重建误差，不是动画观感。和 dyphire 的主观结论合在一起是：HD 上 ArtCNN ≈ FSRCNNX，都比 Anime4K 少改画；SD 脏番上 Anime4K 去脏更猛，ArtCNN 只会发糊或出纹。RAVU 仍是「任意比例、比 CNN 轻」的亮度缩放，不是质量第一。nnedi3 在这张表里没有名次；MPV Anime Build 把它用于真人 HD 或 SD 保纹理参考档，[iT 邦帮忙 2026-11-29](https://ithelp.ithome.com.tw/articles/10402316) 也建议真人用 `ravu-lite`、nnedi3，或只留 `ewa_lanczos` + deband。

Kraken 在这次 X / 网页检索里没有 2025–2026 实测，不能给出口碑。

[classicjazz/mpv-config](https://github.com/classicjazz/mpv-config/blob/master/README.md)（M1 Max 与 M4、mpv 0.41.1、libplacebo 7.360、MoltenVK 1.4.1、macOS Tahoe 26.3）的生产搭配是：亮度 ArtCNN_C4F16（C4F32 注释掉），非整数比用 ravu-zoom-ar-r3，色度 CfL。作者写这两台机器 4K/60 不丢帧。Grug 仍把 ArtCNN 和 KrigBilateral 绑在一起，比这条配置更旧。

shader 只在放大超过约 1.3 倍时生效（Reddit 引用了 `OUTPUT.w LUMA.w / 1.3 >`）。MacBook 屏上看 1080p，ArtCNN 经常根本不跑，画面是 `ewa_lanczos`。

## 3. libplacebo 缩放器

[mpv discussion #14325](https://github.com/mpv-player/mpv/discussions/14325)（ghost，2024-06-16）：

- 日常首选 `ewa_lanczossharp`。
- 锐度：`ewa_lanczos4sharpest` > `lanczos` > `ewa_lanczossharp` > `ewa_hanning`。
- 抗锯齿反过来：`ewa_lanczossharp` 最好，`lanczos` 最差。`ewa_lanczos` 比张量 lanczos 振铃和锯齿更少，略糊。
- `scale-antiring` 只在 `vo=gpu-next` 的极坐标核上生效。`ewa_lanczos4sharpest` 内部把 antiring 固定在 0.8，否则多数人觉得不能看。
- classicjazz 用 `scale-antiring=0.6`，并写明 `dscale-antiring`、`cscale-antiring` 在 gpu-next 上没有作用。
- `sigmoid-upscaling=yes` 在感知线性空间里放大，减轻振铃；只作用于内建 scaler，不作用于 Anime4K/ArtCNN。
- 缩小：classicjazz 用 `dscale=catmull_rom` + `correct-downscaling` + `linear-downscaling`。另有配置写 `dscale=mitchell`。
- `deband=yes` 与缩放独立，建议保留。CNN 之后再开强 deband 会把刚修好的线抹平。

Mac 必须 `vo=gpu-next` 且 `gpu-api=vulkan`。libplacebo 没有 Metal 后端，OpenGL 在苹果平台已废弃，实际驱动是 macvk 加载的 MoltenVK。

## 4. Apple Silicon 上的毫秒数

**Frame Player，M3 Max，画到 3400×2000，mpv 0.41，各 pass 之和：**

| 方案 | 720p | 1080p |
|---|---|---|
| 无 shader | 2.3 ms | 2.9 ms |
| Anime4K CNN x2 M | 3.9 | 6.4 |
| ArtCNN C4F16 DS | 7.2 | 8.5 |
| Anime4K CNN x2 L |  | 8.6 |
| Anime4K CNN x2 VL |  | 15 |
| Anime4K GAN x2 M | 9.9 | 20.7 |
| ArtCNN C4F32 |  | 37 |
| Anime4K GAN x4 UL |  | 39 |
| Restore GAN UL + GAN x2 M |  | 44 |

24fps 预算约 42 ms，60fps 约 17 ms。M3 Max 上 CNN x2 M / C4F16 能进 60fps；VL 只适合 24fps；C4F32 和 GAN 重链会吃满甚至超过 60fps 预算。首次编译约 0.27 秒、丢 3 帧，之后缓存。

**AntonLT/ArtCNN-Metal，M4 Pro 20 核 GPU，模型为 C4F16_DS：**

| 输入 | 原生 Metal | 同一 GLSL 经 libplacebo/MoltenVK |
|---|---|---|
| 1280×800 | 2.22 ms | 4.40 ms |
| 1512×982 | 3.22 ms | 6.37 ms |
| 1920×1080 | 4.84 ms | 9.66 ms |

1080p→4K 约 2 倍。60fps 功耗 7.5–9.3 W 对 20.7–22.7 W。相对官方 ONNX：Metal 69.5 dB，GLSL/MoltenVK 56.0 dB。静态画面 Metal 可跳过未改块，降到 0.07 ms。mpv 用户走的是右列。MPSGraph fp16 在 1512×982 要 6.1–6.3 ms，仍慢于这份手写 Metal。

MoltenVK 本身的坑：

- [mpv #14138](https://github.com/mpv-player/mpv/discussions/14138)，Akemi，2024-05-13：为绕过 MoltenVK 把 drawable 设成 1×1，会造成闪屏、黑屏、卡在 1×1。[PR #13651](https://github.com/mpv-player/mpv/pull/13651)（2024-03）丢弃 ≤1 的 drawable。同一讨论写 ≥120 Hz 的 vsync 抖动和丢帧尚未查清。
- [MoltenVK #1789](https://github.com/KhronosGroup/MoltenVK/discussions/1789)：管线缓存长期只存转出来的 MSL 源码，不存编译后的 Metal PSO。shader 变体第一次编译贵，和 Frame Player 的 0.27 秒对得上。

M1–M5 没有一份同一方法的完整阶梯。能落地的判断：M1/M2 用 Anime4K Fast（M+S）或 ArtCNN C4F16；M3 Max 以上 C4F16 和 CNN x2 M 有余量；C4F32、VL、GAN 不适合 1080p→4K 的 60fps。M5 的 shader 数字这次没检索到，只有下面 RIFE 的 M5 Max 数字。

## 5. Mac 上的 RIFE

| 方案 | 证据 | 实时性 |
|---|---|---|
| VapourSynth + CoreML（K7sfunc `RIFE_COREML`） | [mpv_PlayKit#635](https://github.com/hooke007/mpv_PlayKit/discussions/635)，hooke007，2025-11-15/25，文档对应 M2 Pro、k7sfunc 1.8.1 | 作者写明性能差，建议改 `RIFE_STD`。`fps_den` 锁死为 1，只能整数倍。`be=0` 走 ANE，`be=1` 走 GPU。fp16 量化有不明性能问题，不要开 |
| cinemore RifeMetal | [CinePlayer](https://github.com/cinemore/CinePlayer) 依赖 **RifeMetal 0.1.8**、Anime4KMetal 0.1.4、ArtCNNMetal 0.1.0。FSR/ArtCNN 限 SDR、≤1080p、≤30fps；tvOS 不含 RIFE | 没有公开 ms。闭源 SDK，X 上无人讨论 |
| vs-mlrt | [We0M 移植说明](https://github.com/We0M/realtime-RIFE-portable)、[Arch 中文论坛 2025-12-06](https://forum.archlinuxcn.org/t/topic/15389) | 实时档是 NVIDIA TensorRT。RTX 3070：1080p30 ×2 任意基础模型；1440p24 要用 lite。没有 Mac 实时数据 |
| SVP 4 Mac | [SVP RIFE 文档](https://www.svp-team.com/wiki/RIFE_AI_interpolation)（页面时间 2026-07-31） | 估计表：720p@48 需要 M1 Max 或 M4 这一档；1080p@48 写成 RTX 3070 级，没有把 Apple GPU 列进去。macOS 需 Homebrew `vulkan-loader molten-vk`。M1 上线程数 >1 不可用。模型 4.6 比 4.4 慢约 10–15% |
| Practical-RIFE 4.25 / 4.25-lite | [上游 README](https://github.com/hzwer/Practical-RIFE)：默认仍推荐 **4.25**（2024-09-19），并写动画有明显改善。4.25-lite 为 2024-10-20 | [issue #112](https://github.com/hzwer/Practical-RIFE/issues/112)：4.26 在部分场景出大块伪影，4.25 / 4.22_lite / 4.18 / 4.15_lite / 4.9 没有；**4.25-lite 伪影很多，速度和完整 4.25 差不多**。[issue #150](https://github.com/hzwer/Practical-RIFE/issues/150)：4.26 对某些频闪略好，4.25 快运动更稳，坏伪影更轻，综合仍留 4.25 |
| MLX 移植 rife-mlx | [xocialize/rife-mlx](https://github.com/xocialize/rife-mlx)，M5 Max，fp32，单中间帧 3 次均值 | 480p 168 ms，720p 260 ms，1080p 554 ms，4K 2112 ms。`scale=0.5` 在 1080p 变成 581 ms，没有变快。这是离线推理，不是播放器管线 |
| PyTorch MPS | [Practical-RIFE #146](https://github.com/hzwer/Practical-RIFE/issues/146) | M4 Mac mini、1280×720，约 1 it/s（CPU）到约 7 it/s。24fps 实时需要每秒二十次以上，差着一个数量级。MPS 的 `grid_sample` 不支持 `border` padding |
| 原生 Metal 全分辨率 RIFE | [nimbold/FG-Metal](https://github.com/nimbold/FG-Metal) | M3，1470×956，RIFE v4.26 FP16，GPU 中位 **91.95 ms**，内存 +771 MiB。实验已关闭。24→48 需要每源帧约 42 ms 内算出中间帧，这份做不到 |

Grug 说的「720p24 实时拉到 4K60」没有机器和耗时，和上表对不上。X 上没有第二个人复现。

**24→48 与 24→60：** ×2（23.976→47.952）和 `multi=2`、K7sfunc 的整数倍对齐。24→60 是 2.5 倍，要非等距时间步；`fps_den` 锁 1 的 CoreML 封装做不到干净的 60。48fps 送到 60 Hz 屏会变成 3:2 抖动，除非播放器再插一次或用 120/144 Hz。

## 6. 动画补帧伪影

动画默认一拍二、动作戏一拍三，相邻帧经常完全相同。RIFE 在重复帧上算出零运动，下一对却要吞两拍的位移，于是静止、突然拉扯、轮廓重影交替出现。

[SVFI 文档](https://doc.svfi.group/en/pages/vfi-settings/) 把 “Dedup shots on twos” 和 “twos/threes” 列为动画专用：先把拍二/拍三收成一拍一再插帧。同一页警告：去重会加大帧间运动，而现有模型补大幅运动会变形。去重之后仍不顺，多半是切场被误判，应提高切场阈值。

切场是另一条轴。[SVP 说明](https://www.svp-team.com/wiki/RIFE_AI_interpolation)：阈值高，漏检硬切，两镜头中间糊一帧；阈值低，慢摇被当成切场，变成重复帧顿挫。[Practical-RIFE #34](https://github.com/hzwer/Practical-RIFE/issues/34) 复现了同一交易：SVP 阈值压到 6 以下能消双影，慢摇开始顿。快动物体的双影要到更高输出帧率（有人写 72fps 减轻、90fps 才消失）才压住，Mac 实时达不到。

vs-mlrt 示例脚本把场景阈值放在 0.08–0.16，默认 0.10，并用 `Sc_Mode=1`。设成 0 时每个硬切都会在两个无关画面之间插一帧。Grug 说「自定义切场 = 没有伪影」只是个人声明，和这些长线程相反。

## 建议

日常 mpv（M 系列）：

```
vo=gpu-next
gpu-api=vulkan
hwdec=videotoolbox
scale=ewa_lanczossharp
dscale=catmull_rom
correct-downscaling=yes
linear-downscaling=yes
sigmoid-upscaling=yes
scale-antiring=0.6
deband=yes
```

- 1080p→4K：`ArtCNN_C4F16.glsl`（WEB 用 `C4F16_DS`）+ `CfL_Prediction.glsl`。M3 Max / M4 Pro 以上再试 C4F32，以 Shift+I 的渲染时间低于帧预算为准。
- 480p–720p 脏番：热键切 Anime4K Mode B 或 C，Fast 尺寸（M/S），链首保留 Clamp_Highlights。GAN 不做默认。
- 补帧：Mac 上把 RIFE 当离线或 720p 实验。要实时，SVP 的传统光流比 CoreML RIFE 更接近能看。目标用 ×2 到 48fps，并配合 120 Hz 屏。不要用 4.25-lite 换速度。切场检测保持开启。

## 证据缺口

- X 没有 M1–M5 的 shader 毫秒对比，也没有 rife-metal 的播放实测。
- 未找到公开的 `cinemore/rife-metal` 仓库和耗时；只有 CinePlayer 的 RifeMetal 0.1.8 依赖声明。
- Kraken、nnedi3 在本窗口没有可引用的 Apple Silicon 毫秒。
- rife-mlx 的 554 ms 是单帧 fp32 均值，不是 mpv 管线；不能把它写成「所有 Metal RIFE 都是这个数」，但 FG-Metal 的 92 ms 和 MPS 的 7 it/s 同样到不了 1080p 实时。

---

=== CHANNEL: codex (OpenAI ChatGPT Personal Subscription (Server-side web_search)) ===
# Apple Silicon Mac 上的 mpv 动画画质与补帧取证笔记

**截至 2026 年 11 月 29 日，画质增强和补帧可以分别选型。** 干净动画做 2× 放大，`ArtCNN_C4F16` 是合理的起点。片源已经发糊、线条受损或带缩放伪影时，优先试 Anime4K A/B。补帧方面，SVP 官方把基础 M4 的 RIFE 播放能力举例为 **720p 48 fps**，另有 M5 Pro 的 Core ML 实测显示轻量模型达到 **1080p 单张 14.9–22.7 ms**。两者采用的模型、后端和测试口径不同。**目前的公开证据不足以给出 M1–M5 同条件的逐 shader 耗时表，也不足以确认 `4.25-lite + VapourSynth + mpv + 画质 shader` 能稳定跑 1080p60。** [ArtCNN 模型说明](https://github.com/Artoriuz/ArtCNN#models) · [Anime4K 官方模式](https://github.com/bloc97/Anime4K/blob/master/md/GLSL_Instructions_Advanced.md) · [SVP Mac 官方文档](https://www.svp-team.com/docs/mac/#rife-ai-interpolation) · [M5 Pro 原始基准](https://github.com/smoovplay/smoovplay/blob/main/docs/macos.md#results-apple-m5-pro)

## 1. `bloc97/Anime4K` v4 系列

| 组件 | 定位与适用边界 | 一手来源 |
|---|---|---|
| `Restore_CNN` S / M / L / VL / UL | 【一手实证·官方】五档网络规模，用于原尺寸恢复，针对模糊、压缩损伤和先前上采样留下的伪影。官方给出的相邻档约 2 倍计算量是选档经验值。L 可作 M 与 VL 之间的试档，UL 适合有充足帧预算时对照。 | [高级用法](https://github.com/bloc97/Anime4K/blob/master/md/GLSL_Instructions_Advanced.md) · [v4 发布说明](https://github.com/bloc97/Anime4K/releases) |
| `Restore_CNN_Soft` S / M / L / VL / UL | 【一手实证·官方】同样有五档，针对降采样后出现的振铃和锯齿，以部分锐度换取更稳的轮廓。1080p 压成 720p、细线边缘已有亮边时，可先试 B。 | [v4.0.1 发布说明](https://github.com/bloc97/Anime4K/releases/tag/v4.0.1) · [模式适用表](https://github.com/bloc97/Anime4K/blob/master/md/GLSL_Instructions_Advanced.md# modes) |
| `Upscale_CNN_x2` / `Upscale_Denoise_CNN_x2` | 【一手实证·官方】两者都放大 2×。前者假设输入已经较干净，后者在放大时同时去噪，是 C 模式首段。`AutoDownscalePre_x2/x4` 在两段放大之间调整中间尺寸，减少无谓的高分辨率处理。 | [各 shader 与默认链路](https://github.com/bloc97/Anime4K/blob/master/md/GLSL_Instructions_Advanced.md#advanced-customization) |
| `Clamp_Highlights` | 【一手实证·官方】通常放链首记录亮度统计，在后段限制高光过冲、减轻振铃。已有很强亮边的源仍值得对比 Soft，特别是叠加恢复时。 | [Clamp 与最佳实践](https://github.com/bloc97/Anime4K/blob/master/md/GLSL_Instructions_Advanced.md) |
| `Upscale_GAN_x2` | 【一手实证·源码】主分支可核实 S、M，shader 自标 `v4.1`，在 `MAIN` 阶段运行，按输出尺寸触发。官方 v4.0.1 A/B/C 配方用的是 CNN。【推断/待核实】想要更强的感知锐度，可用 GAN S 单独替换首段 CNN 做 A/B，逐帧看线宽、亮边和细纹理是否抖动。公开证据不足以确认它在 Mac 上的画质或耗时优势。 | [GAN S 源码](https://raw.githubusercontent.com/bloc97/Anime4K/master/glsl/Upscale/Anime4K_Upscale_GAN_x2_S.glsl) · [GAN M 源码](https://raw.githubusercontent.com/bloc97/Anime4K/master/glsl/Upscale/Anime4K_Upscale_GAN_x2_M.glsl) · [官方 Mac 配方](https://github.com/bloc97/Anime4K/blob/master/md/GLSL_Instructions_Mac.md) |

**【一手实证·官方组合】** Mac Fast 档面向 M1/M2 一类 GPU。A 用 `Restore_M → Upscale_x2_M`，B 把首段换为 `Restore_Soft_M`，C 从 `Upscale_Denoise_x2_M` 起步。三条官方链都以 Clamp 开头，之后还有 `AutoDownscalePre_x2/x4` 和条件触发的 `Upscale_x2_S`。HQ 对应把首段 M 换成 VL，尾段 S 换成 M，官方将较高档 Mac 模板标为未经测试。A+A、B+B、C+A 用于至少 2× 放大，额外的恢复发生在较大的中间帧上。1080p 原尺寸播放若只想修线条，优先对比单段 A/B。 [官方 Mac 配方](https://github.com/bloc97/Anime4K/blob/master/md/GLSL_Instructions_Mac.md) · [模式与性能边界](https://github.com/bloc97/Anime4K/blob/master/md/GLSL_Instructions_Advanced.md)

## 2. ArtCNN、其他亮度放大器与色度重建

**【一手实证·项目文档】** `Artoriuz/ArtCNN` 的 `C4F16`、`C4F32` 都是 4 层亮度 2× 模型，16/32 指每层滤波器数，对应约 1.2 万/4.8 万参数，与 FP16/FP32 无关。无后缀版为中性放大，`DS` 同时去噪与锐化，`DN` 去噪并软化。`R8F64` 和 `R16F96` 是约 92.6 万和 400 万参数的残差网络，主要面向离线任务，主线亮度 R 模型以 ONNX 提供。带 `Chroma` 后缀的模型有独立用途，须按发布资产确认格式。v1.6.2 更新了 `R8F64_Chroma` 和 `Chroma_DN` 的压缩退化训练。 [ArtCNN 模型表](https://github.com/Artoriuz/ArtCNN#models) · [v1.6.2 发布资产](https://github.com/Artoriuz/ArtCNN/releases/tag/v1.6.2)

| 方案 | 画质与性能证据 | 一手来源 |
|---|---|---|
| **ArtCNN / Anime4K / FSRCNNX** | 【一手实证·基准】`funnyplanter/CuNNy` 用 RTX 4090、mpv `gpu-next`/Vulkan、1080p 动画放大到 4K，粗读平均帧耗时。Anime4K Upscale VL/UL 为 **1.70/2.65 ms**，ArtCNN C4F16/F32 **JAX 版本**为 **1.97/7.20 ms**，`igv/FSRCNN-TensorFlow` 的 FSRCNNX 8/16 为 **0.60/2.36 ms**。该作者的画质综合分里，ArtCNN C4F16/F32 为 **0.920/0.973**，Anime4K VL/UL 为 **0.764/0.780**，FSRCNNX 16 为 **0.750**。这些结果对应单个放大器和该套测试。 | [CuNNy 原始表与命令](https://github.com/funnyplanter/CuNNy/blob/master/results/README.md#frametimes) · [FSRCNNX 上游](https://github.com/igv/FSRCNN-TensorFlow) |
| **干净片源与带噪片源** | 【一手实证·基准】另一组 RTX 4060 原始测试把 11 帧真人素材缩小、加退化、再放大。干净组 FSRCNNX 16 AR／RAVU-zoom／ArtCNN C4F16 DS AR 的亮度 PSNR 为 **50.49／49.91／47.89 dB**，加颗粒组为 **42.35／42.28／45.09 dB**，对应耗时 **6.0／1.6／4.9 ms**。这组结果具体显示，DS 的收益取决于输入退化。 | [HumbleUser33/MPCVR-Plus 的测试方法与结果](https://github.com/HumbleUser33/MPCVR-Plus/blob/dlss5/README-DLSS5.md) |
| **RAVU / NNEDI3** | 【一手实证·源码和基准】`bjin/mpv-prescalers` 的 `ravu-lite` 是轻量亮度倍增器，`ravu-zoom` 可直接按任意倍率输出，在目标分辨率运行，作者提醒它通常比 Lite 慢。上述 RTX 4090 的 Lite AR r3/r4 为 **0.14/0.18 ms**。NNEDI3 有不同神经元数及窗口变体。【推断/待核实】1080p→1440p 这类非整数倍率，Zoom 值得和内建 scaler 对照。所查资料缺少同口径的 Mac NNEDI3 与 FSRCNNX 排名。 | [bjin 上游说明](https://github.com/bjin/mpv-prescalers) · [RTX 4090 原始表](https://github.com/funnyplanter/CuNNy/blob/master/results/README.md#frametimes) · [Doom9 的 NNEDI3 / FSRCNNX 讨论](https://forum.doom9.org/archive/index.php/t-186361.html) |
| **CfL / KrigBilateral / ArtCNN Chroma** | 【一手实证·源码和基准】CfL 用亮度预测色度，KrigBilateral 用亮度引导色度估计。Artoriuz 把一张宣传图做成近无损 4:2:0，再重建，旧 `C4F32_Chroma` **43.68 dB**、CfL **39.99**、CfL Lite **39.77**、Krig **38.60**、双线性 **34.20**。单图测试的边界是亮度与色度不相关时，亮度引导也可能误判。当前 ArtCNN Chroma 模型面向 BT.709 4:2:0，官方要求先做双线性色度放大。 | [Artoriuz 原始色度测试](https://artoriuz.github.io/blog/mpv_upscaling.html#chroma-results) · [CfL 源码](https://github.com/Artoriuz/glsl-chroma-from-luma-prediction) · [Krig 源码](https://gist.github.com/igv/a015fc885d5c22e6891820ad89555637) · [当前模型约束](https://github.com/Artoriuz/ArtCNN#models) |
| **Kraken** | 【推断/待核实】能定位到的 `krakenunbound/kraken-upscale` 是 Windows 视频增强应用。所查资料未能把“Kraken”对应到可在 mpv 加载的特定 GLSL 文件、版本或 Mac 跑分，因此暂无可比数据。 | [同名项目](https://github.com/krakenunbound/kraken-upscale) |

**【推断/待核实·Mac 试档】** 干净 2× 源先试 `C4F16`，预算充足再比 `C4F32`。有压缩噪声时对比 DN 和 DS，看线条周围是否被二次锐化。发糊或已经缩放过的动画，优先按 Anime4K A/B 的退化类型选。亮度放大先启用一条主链，色边确实可见时再单独对比 CfL Lite、CfL 或 Krig。 [ArtCNN 作者的亮度与色度对照](https://artoriuz.github.io/blog/mpv_upscaling.html) · [Anime4K 模式适用表](https://github.com/bloc97/Anime4K/blob/master/md/GLSL_Instructions_Advanced.md)

## 3. `gpu-next` / `libplacebo` 内建参数

| 参数 | 可核实的效果与试用边界 |
|---|---|
| `ewa_lanczos` / `ewa_lanczossharp` | 【一手实证·手册/源码】两者都是椭圆加权 Jinc。前者可用半径调锐度，半径增大会加强振铃。后者轻微锐化，是 `high-quality` 配置的放大器。手册明确写有隐式防振铃的是 `ewa_lanczos4sharpest`，选 `ewa_lanczossharp` 时仍应看 `scale-antiring` 的实际设定。 [mpv 手册](https://mpv.io/manual/master/#gpu-renderer-options) · [libplacebo 滤波器源码](https://raw.githubusercontent.com/haasn/libplacebo/master/src/filters.c) |
| `spline36` / `mitchell` | 【一手实证·源码/手册】`spline36` 是 3-tap 样条，`mitchell` 是半径 2 的 Mitchell–Netravali，默认 B=C=1/3。【推断/待核实】前者适合做轻量缩放对照，后者可用来对比尖锐滤波造成的亮边。最终锐度也受 shader 的 2× 输出是否还要回缩影响。 [libplacebo 源码](https://raw.githubusercontent.com/haasn/libplacebo/master/src/filters.c) · [mpv 手册](https://mpv.io/manual/master/#gpu-renderer-options) · [Artoriuz 的回缩对照](https://artoriuz.github.io/blog/mpv_upscaling.html) |
| `scale-antiring` / `dscale-antiring` | 【一手实证·手册】范围 **0–1**，通用默认 **0**，`high-quality` 设 **0.6**。`gpu-next` 的防振铃可作用于 EWA，且对可分离降采样器禁用 `dscale-antiring`。过强钳制也可能带来新的边缘伪影。 [防振铃参数](https://mpv.io/manual/master/#options-scale-antiring) |
| `sigmoid-upscaling` | 【一手实证·手册】默认开启，放大时用 S 形变换减轻振铃被突出，启用时取代 `linear-upscaling`。默认 `center=0.75`、`slope=6.5`。 [mpv 参数说明](https://mpv.io/manual/master/#options-sigmoid-upscaling) |
| `deband` | 【一手实证·手册】压低色带及部分量化伪影，代价是细纹理可能变软。默认 **iterations=1、threshold=48、range=16、grain=32**。阈值越大越容易吃细节，增大 `range` 可搜索更宽的渐变，减小则平滑更强，`grain` 用噪声遮盖残余色带。动画可用天空、暗部渐变和有意保留颗粒的镜头一起对照。 [deband 参数](https://mpv.io/manual/master/#options-deband) |

## 4. Apple Silicon 的实际证据与 macvk 坑点

| 机器或环境 | 已公开的观察 | 数据边界 |
|---|---|---|
| **M1 Max Mac Studio、M4 MacBook Air** | 【一手实证·作者自测】`classicjazz/mpv-config` 在 mpv 0.41.1、libplacebo 7.360.0、MoltenVK 1.4.1、macOS 26.3 上报告配置内 shader 在 **4K/60 fps 无掉帧**。默认亮度链用 C4F16 或 RAVU，C4F32 在配置中注释。 | 作者提供了配置与运行结果，缺少逐 pass 毫秒、连续播放时长和统一测试片段。 [原始配置与 Performance Notes](https://github.com/classicjazz/mpv-config#performance-notes) |
| **M1 Pro，MoltenVK vs OpenGL 4.1** | 【一手实证·Reddit 原始跑分】发帖者自建图形测试，报告 CPU 受限场景约 **3–6×**、GPU 受限场景约 **1.5×** 的 MoltenVK 优势。 | 测试负载是通用绘制，不能据此换算 Anime4K 或 ArtCNN 的毫秒数。 [Reddit 原帖](https://www.reddit.com/r/macgaming/comments/1rghcsx/made_a_moltenvk_vs_opengl_41_benchmark_tool_and/) · [测试源码](https://github.com/benyoon1/vulkan-vs-opengl) |
| **macvk / MoltenVK** | 【一手实证·手册和 Issue】`macvk` 是 mpv 的 macOS Vulkan 上下文，MoltenVK 将 Vulkan 映射到 Metal。`mpv#17258` 记录 libplacebo 7.360.0 升级后出现间歇闪烁，2026 年 3 月 libplacebo 加了 timeline semaphore workaround。更早的 `#13792` 则附有 60 fps ×2 播放时的刷新率下降和掉帧复现。 | 闪烁、显示同步掉帧和 shader 算力是三种不同的排查线索。mpv 提供 `macos-render-timer=callback/precise/system/feedback` 供对照。 [MoltenVK](https://github.com/KhronosGroup/MoltenVK) · [闪烁 Issue #17258](https://github.com/mpv-player/mpv/issues/17258) · [掉帧 Issue #13792](https://github.com/mpv-player/mpv/issues/13792) · [mpv 渲染计时选项](https://mpv.io/manual/master/#options-macos-render-timer) |

**【推断/待核实·复测口径】** 基础 M1/M2/M3/M5 及各 Pro/Max 的同设置逐 shader 数据仍是缺口。实测时固定片源、输出像素、刷新率、后端和解码模式，用 mpv `Shift+I` → `2` 确认 pass 真正触发，分别记录首次编译卡顿、预热后逐 pass 耗时和持续掉帧。24/48/60 fps 的输出帧间隔分别约 **41.67/20.83/16.67 ms**，解码、色度、OSD 和呈现也要占预算。 [Anime4K 官方 profiler 说明](https://github.com/bloc97/Anime4K/blob/master/md/GLSL_Instructions_Advanced.md#best-practices) · [mpv 统计界面](https://mpv.io/manual/master/#stats)

## 5. Mac 上的 RIFE 路线

| 路线 | 可核实的状态和性能 |
|---|---|
| **SVP 4 Mac / ncnn Vulkan** | 【一手实证·官方】Mac 版支持 RIFE，官方以 M4 **720p48** 为例，通用 GPU 表还把 M1 Max列入同档，并标注为估算。TensorRT 栏针对 NVIDIA。mpv 接 VapourSynth 时，SVP 建议用 `hwdec=auto-copy` 让滤镜可以访问帧。 [SVP Mac](https://www.svp-team.com/docs/mac/) · [RIFE 硬件估算](https://www.svp-team.com/docs/rife-ai/) |
| **VapourSynth + `AmusementClub/vs-mlrt`** | 【一手实证·源码】Apple 后端是 `vsort-coreml`，Python 封装有 `Backend.ORT_COREML` 和 `RIFEModel.v4_25_lite`。该组合的公开端到端 Mac 跑分仍缺，尤其是 ONNX 图的 Core ML 分区、格式转换、copy-back 和 mpv shader 同时开启时。 [项目与后端表](https://github.com/AmusementClub/vs-mlrt) · [封装源码](https://raw.githubusercontent.com/AmusementClub/vs-mlrt/master/scripts/vsmlrt.py) |
| **`cinemore/rife-metal`** | 【一手实证·项目文档】原生 Swift 包和 CLI，走 MPSGraph 与自定义 Metal warp，接收 `CVPixelBuffer`，支持任意时间点。内置 **完整 4.25**，Lite 列在后续事项。`hq` 全尺寸、`balanced` 半尺寸内部网格、`fast` 四分之一尺寸。4K30 是 `fast` 的设计目标，仓库给了参考图一致性验证，所查页面没有可核实的分芯片持续播放跑分。 [上游 README](https://github.com/cinemore/rife-metal) · [发布记录](https://github.com/cinemore/rife-metal/releases) |
| **M1 Pro，Practical-RIFE 4.25** | 【一手实证·技术基准】fastforks 测 1920×1080 单张生成，MPS 原版 FP32 **169 ms**、Portable MPS FP16 **106 ms**、Portable MLX FP16 **78.5 ms**。这组全尺寸 4.25 测试的单次延迟已超过 24→48 的串行预算。 [fastforks 原始基准](https://fastforks.dev/models/rife#other-devices) |
| **M2 Max，Core ML 对照 ncnn** | 【一手实证·项目基准】`wasim-osman/60FPSVideo` 的 1080p Core ML 转换测到约 **39 ms/次、25.9 次/s**，`.all` 约 **307 ms/次**。同项目的 VapourSynth+ncnn/MoltenVK 测试报告 **0.47× 实时**，并行峰值 **42 输出 fps**。单次推理、持续播放与并行离线吞吐各有自己的口径。 [原始测试与环境](https://github.com/wasim-osman/60FPSVideo) |
| **M5 Pro，Core ML 4.22 lite** | 【一手实证·项目基准】`smoovplay/smoovplay` 测 30 次中位数，包含张量拷贝，`motion scale=0.5` 下 720p/1080p 分别为 GPU `base` **11.0/22.7 ms**、GPU `lean3` **7.5/14.9 ms**。全尺寸运动网格下 1080p 分别是 **29.8/24.7 ms**。项目按 **30→60** 每输入帧生成一张的预算判定可行。`lean3` 改了中间计算，参考一致性有所下降。该结果尚无长时间持续播放验证。 [M5 Pro 原始表与测试边界](https://github.com/smoovplay/smoovplay/blob/main/docs/macos.md#results-apple-m5-pro) |

**【一手实证·权重及速度对照】** `hzwer/Practical-RIFE` 把完整 4.25 列为多数场景的默认选择，也发布了更低计算量的 4.25-lite。fastforks 在 RTX 5060 Ti、1080p、同一 TensorRT FP16 口径测得 **4.25 17.6 ms、4.25-lite 14.1 ms**，Lite 在其 DAVIS 测试里的分数也略低。【推断/待核实】这个差值无法直接换算成 Mac 的 Core ML 或 Metal 速度。能确定的是应实测具体图和设备分配，M2 Max 与 M5 Pro 两组结果都显示 ANE 在其 RIFE 图上明显慢于 GPU。 [上游权重说明](https://github.com/hzwer/Practical-RIFE#trained-model) · [4.25 与 Lite 原始对照](https://fastforks.dev/models/rife) · [M2 Max 基准](https://github.com/wasim-osman/60FPSVideo) · [M5 Pro 基准](https://github.com/smoovplay/smoovplay/blob/main/docs/macos.md#results-apple-m5-pro)

## 6. 24→48 / 60 的 cadence 与动画伪影

- **【一手实证·接口】【推断·时间戳计算】24→48 是整数倍。** 每对源帧在 `t=0.5` 生成一张，24 fps 源需约 **24 次生成/s**。24→60 若按均匀输出时间戳精确取样，两个源帧间隔中依次出现 `0、0.4、0.8、0.2、0.6`，之后回到 `0`。每秒约 **48 次生成**，因为每五个输出时间点只有一个和源帧对齐。约 23.976 fps 源与 **47.952/59.94** 配对可保留对应的整数倍或 5:2 关系。 [RIFE 任意时间点接口](https://github.com/AmusementClub/vs-mlrt/wiki/RIFE) · [59.94 与 60 的原始对照](https://github.com/wasim-osman/60FPSVideo#headline-result)
- **【一手实证·mpv 手册】【推断·显示节奏】显示刷新率另算。** 24 fps 在固定 60 Hz 以 2:3 重复显示会产生节奏不均。48 fps 在固定 60 Hz 同样存在周期性重复，固定 120 Hz 可整除 24 和 60，48 fps 则宜配 48/96 Hz 或能匹配的可变刷新。mpv 的 `interpolation` / `tscale` 是显示侧时间采样与混帧，用来处理刷新率失配。 [mpv 显示同步与插值](https://mpv.io/manual/stable/#options-video-sync) · [同步案例](https://github.com/mpv-player/mpv/discussions/18323)
- **【一手实证·实现与样例】一拍二／一拍三的重复帧承载创作节奏。** 24 fps 中，一张画分别保持约 83/125 ms。普通相邻帧补帧会保留大部分停格，把补出来的运动集中在换画处，快速换姿势、遮挡、嘴型和移动背景上尤其值得逐帧检查。`NevermindNilas/TheAnimeScripter` 的去重和多轮重采样会主动重新分布这些停格。项目文档说明两轮可缓解一拍二、三轮可减轻一拍三，也记录了细节损失、额外推理开销与奇数轮约半个源帧的画面提前。 [动画重采样与去重实现](https://github.com/NevermindNilas/TheAnimeScripter/blob/main/PARAMETERS.MD)
- **【一手实证·官方及社区复现】硬切时应让输出取切点同侧的源帧。** 漏检会在两个镜头间生成融化或重影，误判则在快速平移、闪光或字幕突现时带来停顿。SVP 暴露场景阈值。社区还记录了相似构图硬切被全局阈值漏掉的案例，并用局部块变化与前后帧对照补充检测。 [SVP Scene change threshold](https://www.svp-team.com/docs/rife-ai/) · [社区场景检测实现与校准记录](https://github.com/weltexstudio12/svp-rife-setup)

**社区取证范围。** 六轮 web 搜索交叉核对了官方手册、作者源码、原始基准和 Issue。Reddit 有可追溯的 [M1 Pro 通用图形跑分](https://www.reddit.com/r/macgaming/comments/1rghcsx/made_a_moltenvk_vs_opengl_41_benchmark_tool_and/) 和较早的 [M1 动画播放约 60% GPU 占用自报](https://www.reddit.com/r/mpv/comments/rqy6bg/)，后者没有每帧毫秒。GitHub 有 [MoltenVK 闪烁复现和修复](https://github.com/mpv-player/mpv/issues/17258) 及 [macOS 呈现掉帧复现](https://github.com/mpv-player/mpv/issues/13792)。Doom9 的 [缩放算法原讨论](https://forum.doom9.org/archive/index.php/t-184985.html) 可从索引定位，但正文抓取失败，量化结果以上文直接打开的基准为准。X 未找到可核对芯片、模型、分辨率和计时口径的原帖。

---

=== CHANNEL: github_audit (GitHub API Second-Pass Repo Verifier) ===
## 二阶段核验：各路提及 GitHub 仓库的真实热度与维护状态
- **[riolet/poline](https://github.com/riolet/poline)** — ❌ 冷门且长期停更 (241⭐, 3515天未更新) · 最近推送: `2017-04-14` · `未归档` · Issues: 0 · 简介：Python one-liners: Awk-like one-liners for python
