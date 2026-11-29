# 大调查（Deep Survey）聚合调研报告

- **调研主题**：Apple Silicon GPU 规格对照表（用于估算视频 shader 负载跨芯片换算）：M1、M2、M3、M4、M5 各代基础版/Pro/Max（如有 M5 Pro/Max 或 M6 已发布也包含）的 GPU 核心数、GPU 最高频率 MHz、FP32 TFLOPS、内存带宽 GB/s、是否有硬件光追/动态缓存、M5 GPU 中 Neural Accelerator 的作用；MacBook Air M5 8核与10核 GPU 两个版本的区别与无风扇持续性能（降频）实测；各机型屏幕原生像素分辨率（Air 13/15、Pro 14/16）。请给出 Apple 官方规格页、Notebookcheck、AnandTech/Chips and Cheese、Geekbench Metal 分数等来源与数值。
- **档位模式**：`fast` · **生成时间**：2026-11-30 01:22:22
- **本地完整归档目录**：`/Users/asashiki/.cache/deep-survey/runs/20261130-011835-apple-silicon-gpu-shader-m1-697cba`

## 通道执行与容错状态
- ✅ **hn** (Hacker News Algolia Official Index (Points + Comments Calibration)) — 成功，耗时 5.44s（HN 帖子 4 条 / 评论 8 条） · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261130-011835-apple-silicon-gpu-shader-m1-697cba/channels/hn.md`
- ✅ **github** (GitHub Official Search & REST API (gh CLI)) — 成功，耗时 17.13s（仓库 4 个 / Issue 1 条） · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261130-011835-apple-silicon-gpu-shader-m1-697cba/channels/github.md`
- ✅ **agy** (Google Antigravity Subscription (Google Search Grounding)) — 成功，耗时 78.19s · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261130-011835-apple-silicon-gpu-shader-m1-697cba/channels/agy.md`
- ✅ **codex** (OpenAI ChatGPT Personal Subscription (Server-side web_search)) — 成功，耗时 140.56s（原生搜索 4 次） · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261130-011835-apple-silicon-gpu-shader-m1-697cba/channels/codex.md`
- ⚠️ **grok** (xAI Grok Subscription (Server-side X Search + Web Search)) — `timeout`：Grok 检索超时 (210s)
- ✅ **github_audit** (GitHub API Second-Pass Repo Verifier) — 成功，耗时 9.26s · 原文：`/Users/asashiki/.cache/deep-survey/runs/20261130-011835-apple-silicon-gpu-shader-m1-697cba/channels/github_audit.md`

---

## 各存活通道原始取证汇总（离线兜底拼接）

=== CHANNEL: hn (Hacker News Algolia Official Index (Points + Comments Calibration)) ===
# Hacker News 官方索引与社区热度校准
- 检索词组：`Apple Silicon GPU shader`, `Apple Silicon GPU specifications`, `M5 Air GPU throttling`
- 命中帖子：4 条；一线工程师评论摘录：8 条

## 一、HN 帖子与热度分级
- **[Launch HN: RunAnywhere (YC W26) – Faster AI Inference on Apple Silicon](https://news.ycombinator.com/item?id=47326101)** — 🔥 HN 高热讨论 (240 pts · 153 评论) · 日期: `2026-03-10` · [原文链接](https://github.com/RunanywhereAI/rcli)
- **[Show HN: Phosphor – a CRT TV video player for your Mac](https://news.ycombinator.com/item?id=48969619)** — 🧩 小范围讨论 (4 pts · 3 评论) · 日期: `2026-07-19` · [原文链接](https://github.com/JoAz111/Phosphor)
- **[Show HN: LTXMac a native Mac app to do text to video generation](https://news.ycombinator.com/item?id=46551078)** — ⚠️ 极低热度 (3 pts · 0 评论；缺乏社区验证) · 日期: `2026-01-09` · [原文链接](https://james-see.github.io/ltx-video-mac/)
- **[Native Pytorch distributed training backend for Apple Silicon](https://news.ycombinator.com/item?id=47469070)** — ⚠️ 极低热度 (1 pts · 0 评论；缺乏社区验证) · 日期: `2026-03-21` · [原文链接](https://github.com/mps-ddp/mccl/tree/master)

## 二、HN 评论区实战反馈摘录
- **@serialx** (`2024-05-13`, 讨论串《GPUs Go Brrr》, [链接](https://news.ycombinator.com/item?id=40342795))：Actually, llama.cpp running on Apple silicon uses GPU(Metal Compute Shader) to inference LLM models. Token generation is also very memory bandwidth bottlenecked. On high end Apple silicon it's about 400MB/s to 800MB/s, comparable to NVIDIA RTX 4090, which has memory bandwidth of 1000MB/s. Not to mention that Apple sili
- **@raphlinus** (`2023-06-08`, 讨论串《Xilem Vector Graphics [video]》, [链接](https://news.ycombinator.com/item?id=36246120))：Vello is progressing well, it's most of what I spend my time on these days. I can't promise a date for a stable version, but I would say that for the most part we're on our roadmap. I'm also interested in quantitative comparisons with the Rive renderer. My personal feeling is that the compute shader approach is more sc
- **@microtonal** (`2023-05-27`, 讨论串《Ask HN: What is an A.I. chip and how does it work?》, [链接](https://news.ycombinator.com/item?id=36093880))：Apple Silicon Macs have special matrix multiplication units (AMX) that can do matrix multiplication fast and with low energy requirements [1]. These AMX units can often beat matrix multiplication on AMD/Intel CPUs (especially those without a very large number of cores). Since a lot of linear algebra code uses matrix mu
- **@nerpderp82** (`2024-01-04`, 讨论串《AMD proposes an FPGA subsystem user-space interface for Linux》, [链接](https://news.ycombinator.com/item?id=38872852))：I think you are looking at it from the wrong perspective. It doesn't take 100x the devs to make FPGA compelling on the desktop or the server. Just like bespoke accelerators in Apple Silicon are used behind a library, so too will the accelerators implemented via FPGAs. The program itself can be copied a billion times. Y
- **@morphle** (`2024-12-25`, 讨论串《Ask HN: Resources for general purpose GPU development on Apple's M* chips?》, [链接](https://news.ycombinator.com/item?id=42510996))：It is not the first time they built super computers from off the shelf Apple machines [1]. M4 supercomputers are cheaper and it also will be lower Capex and Apex for most datacenter hardware. >do you happen to have some further information on that? Yes, the information is in my highly detailed custom documentation for 
- **@Rohansi** (`2025-09-15`, 讨论串《Analyzing the memory ordering models of the Apple M1》, [链接](https://news.ycombinator.com/item?id=45254348))：> The same as having lots of FLOPS on paper doesn't necessarily mean you'll get to use all that compute, if you're waiting on memory all the time. The opposite case is also possible. You can be compute limited. Or there could be bottlenecks somewhere else. This is definitely the case for Apple Silicon because you will 
- **@thisislife2** (`2024-03-18`, 讨论串《6.2 GHz Intel Core I9-14900KS Review》, [链接](https://news.ycombinator.com/item?id=39745640))：Linux and *bsd run crippled on M series chips as Apple doesn't provide the hardware specifications or device APIs for system programmers for utilising the GPU etc on its SoC. Linux developers are forced to reverse engineer everything for the Apple Silicon because Apple is hostile to system developers. This in in sharp 
- **@paulmd** (`2022-05-13`, 讨论串《The Apple GPU and the impossible bug》, [链接](https://news.ycombinator.com/item?id=31369540))：To be blunt, you're asking about questions that could be solved with a quick google and you are coming off as a bit of a jerk asking for very specific citations with exact specific wording for basic facts like this that, again, could be solved by looking through the wikipedia for "apple silicon" and then bouncing to a

---

=== CHANNEL: github (GitHub Official Search & REST API (gh CLI)) ===
# GitHub 官方索引与热度校准报告
- 检索词组：`Apple Silicon GPU shader`, `Apple Silicon GPU specifications`, `M5 Air GPU throttling`, `MacBook native display resolutions`
- 命中去重仓库数：4；高讨论度 Issues 数：1

## 一、仓库热度与维护健康度分级（客观 API 指标）
- **[tillahoffmann/jax-mps](https://github.com/tillahoffmann/jax-mps)** — ✅ 成熟活跃方案 (248⭐, 近33天活跃) · `C++` · Forks: 32 · 最近推送: `2026-10-27` · `未归档`
  - 简介：A JAX backend for Apple Metal Performance Shaders (MPS), enabling GPU-accelerated JAX computations on Apple Silicon.
- **[nmbr73/Shaderfuse](https://github.com/nmbr73/Shaderfuse)** — 🧩 垂直小众活跃 (80⭐, 今日活跃；需核实功能深度) · `Lua` · Forks: 12 · 最近推送: `2026-11-28` · `未归档`
  - 简介：Shadertoy.com WebGL shaders converted to DCTL Fuses for use with Version 18 of Blackmagic Design's DaVinci Resolve and/or BMD's Fusion running on Windows (with nvidia GPU) or (Apple Silicon) macOS.
- **[vincyb/Installing-Comfyui-for-Apple-Mac-Silicon](https://github.com/vincyb/Installing-Comfyui-for-Apple-Mac-Silicon)** — 🧩 垂直小众活跃 (48⭐, 近344天活跃；需核实功能深度) · Forks: 3 · 最近推送: `2025-12-20` · `未归档`
  - 简介：This is missing installation instruction for installing Comfyui on Apple Mac M1/M2, Metal Performance Shaders (MPS) backend for GPU
- **[thebasedcapital/ane-infer](https://github.com/thebasedcapital/ane-infer)** — 🧩 垂直小众活跃 (35⭐, 近58天活跃；需核实功能深度) · `Rust` · Forks: 6 · 最近推送: `2026-10-02` · `未归档`
  - 简介：Apple Neural Engine (ANE) LLM inference engine — reverse-engineered private APIs, Metal GPU shaders, hybrid ANE+GPU+CPU on Apple Silicon. 32 tok/s matching llama.cpp, 3.6 TFLOPS fused ANE mega-kernels.

## 二、高讨论度 GitHub Issues（真实踩坑与社区反馈）
- [LegionIO/legion-interlink: fix(thread): pause matrix canvas animation when window is hidden or unfocused](https://github.com/LegionIO/legion-interlink/issues/25) (评论数: 0, 状态: closed)

---

=== CHANNEL: agy (Google Antigravity Subscription (Google Search Grounding)) ===
# Apple Silicon GPU 规格对照与视频 Shader 负载换算调研报告（Google 全网取证）

> **调研范围**：Apple M1 / M2 / M3 / M4 / M5（含 Pro/Max/Ultra）及已发布的 M6 GPU 规格、M5 GPU Neural Accelerator 机制、MacBook Air M5 8 核 vs 10 核 GPU 无风扇持续性能降频实测、各机型屏幕原生像素分辨率。  
> **数据口径说明**：Apple 官方不公布 GPU 最高频率与理论 FP32 TFLOPS，表中频率与 TFLOPS 为硬件评测/基准库（Notebookcheck、CPU-Monkey、Flopper 等）估算值；其余核心数、带宽与特性对照 Apple 官方与维基百科/评测机构数据。

---

## 一、Apple Silicon 各代 GPU 规格总对照表（M1 ~ M6）

> **架构基础**：Apple Silicon GPU 每核均包含 **128 个执行单元 / ALU**，采用统一内存架构（UMA），带宽直接决定高分辨率纹理采样与视频后处理 Shader 的吞吐上限（[Wikipedia](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQEMGMjEf8xUyrUVKtY8masdt4ouqifh572c4SBUaTJsfLaeP3AcQB_LDwtui4r7AR_Aj8p-pk0zcYCrY51MMyHuPWgvVXeMwRDhKadcXMcpWBTQc9gE3ctELHnvnA==)、[LLMCheck](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQEg8OB-ATBJiI3Kz5WRcOGoVFiAFcl4JAi_thQVxTIER6OkkK8aSyeWN9HB7jTi9ODicExQbvbCp0XwvEIsNTYZvuVtjhnNSpV_Xn8RIksjts8HAKRJOZ_emDSdkR1OJMDDGKQGKim5dYOO8brSBw==)）。

| 代际 / 型号 | GPU 核心数 | 估算最高频率 (MHz) | 估算 FP32 算力 (TFLOPS) | 统一内存带宽 (GB/s) | 硬件光追 / 动态缓存 | Geekbench Metal 参考分 | 关键特性 / 备注 |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **M1** (Base) | 7–8 核 | ~1278–1300 | ~2.6 (8 核) | ~68–100 *(基础版)* | 无 / 无 | — | Metal 3；[JDHodges](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHzsV5jXMZ1Wpl38jQ7-Fqx5rrrxD9mWL2jlmHq_Qa86_s3WQN8Pt9Bt1KIOZdR8UYQ0JH5lnkJ2KEIxgaSpk0UF6GmuCNanq8VkOYW92iaofK_X3u-jMMuoeSJZ1ORQHI7q04wFggZ46PgW0WeEYZR7cyep_7kM_x4Pg==) |
| **M1 Pro** | 14–16 核 | ~1300 | ~5.2 (16 核) | 200 | 无 / 无 | — | [LLMCheck](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQEg8OB-ATBJiI3Kz5WRcOGoVFiAFcl4JAi_thQVxTIER6OkkK8aSyeWN9HB7jTi9ODicExQbvbCp0XwvEIsNTYZvuVtjhnNSpV_Xn8RIksjts8HAKRJOZ_emDSdkR1OJMDDGKQGKim5dYOO8brSBw==) |
| **M1 Max** | 24–32 核 | ~1300 | ~10.4 (32 核) | 400 | 无 / 无 | ~60,000 | [Geekbench](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFjwf20-I4dLf2vXmU3maImO759X3jYZnpY1EHjGmGC4AQAr44jralu4vrYVk-iAboSOT-47SHuzrr5EqlXHQ_xsD8LAJPtEj_IC_iNwSQo7Sj5gP3wsPvTfIqM3sFD_S7xXIsr) |
| **M2** (Base) | 8–10 核 | ~1398 | ~3.6 (10 核) | 100 | 无 / 无 | — | Metal 3 |
| **M2 Pro** | 16–19 核 | ~1400 | ~6.8 (19 核) | 200 | 无 / 无 | — | — |
| **M2 Max** | 30–38 核 | ~1400 | ~13.6 (38 核) | 400 | 无 / 无 | — | M2 Ultra (60–76 核) Metal ~200,000 |
| **M3** (Base) | 8–10 核 | ~1400–1600 | ~4.1 (10 核) | 100–153 | **有 / 有** (初代) | — | 首次引入硬件光追、动态缓存、Mesh Shading |
| **M3 Pro** | 14–18 核 | ~1400–1600 | — | 150–307 *(代际上限)* | **有 / 有** | — | — |
| **M3 Max** | 30–40 核 | ~1400–1600 | ~18.0 (40 核) | 300–400 (上限 546+) | **有 / 有** | — | M3 Ultra (60–80 核) Metal ~231,000 |
| **M4** (Base) | 10 核 | ~1400–1600+ | — | 120–153 | **有 / 有** (2 代) | — | 38 TOPS NPU |
| **M4 Pro** | 16–20 核 | ~1400–1600+ | — | 273–307 | **有 / 有** | — | — |
| **M4 Max** | 32–40 核 | ~1400–1600+ | — | 410–546 | **有 / 有** | — | — |
| **M5** (Base) | 8–10 核 | ~1400–1600+ | ~4.2 (10 核) | 153 | **有 / 有** (3 代光追) | — | **新增每核 GPU Neural Accelerator**、Metal 4（[Apple](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGNpwXVRCxEDBf0JTEEHKMN5as8jwWYX-xcPx-8Q9A1lHBS3gHpqyIxxj9JhifjfB3EhC1n2ggkRZrf7aP1ttvglwHW9qyOCywava1qHFMRoftPxwaZsVMISvcgHw==)、[Flopper](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQE6OLG0boFmobMTt7vexJupiodwce4ULJFOasseGzmgCkfLiD2jpVYQVedYEE0pxq3wG8gXMfD0Pqio_FpW5RlLTpGrWkEsFSfqBv9SyBJzdNXZs3sD)） |
| **M5 Pro** | 16–20 核 | ~1500–1600+ | — | 307 | **有 / 有** | — | [Apple](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFfnXddJKucD8MbIS-JRk0aIBqBaTSQ8-lSRz967U_sWB55-evgMvBKRjZUmZuuZXvBJaoXBzxFjPEHM2OLaVvhicpcAsIkESQ1yhWmGhdO8GrvyN4YPI3v_P_RgQ==) |
| **M5 Max** | 32–40 核 | ~1600+ | ~20.5 (40 核 FP32) | 546–614 | **有 / 有** | **~226,000+** | 混合精度/Tensor 算力因 Neural Accelerator 大幅高于 FP32（[CPU-Monkey](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQG-VkEaaN7O5NeKGPp8cKG8bgyazavcY6AbI4jq1RLUZ1mBaQAIBo2DT6bp9KtNnlVa0iQDYlQN7FGNd27WSxiz1NrhsQwRRJO7m0iiy95egG7TyErrzH87nivH8pSbHG0ViwnNLClQfmL6ZT9L)、[Geekbench](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQFjwf20-I4dLf2vXmU3maImO759X3jYZnpY1EHjGmGC4AQAr44jralu4vrYVk-iAboSOT-47SHuzrr5EqlXHQ_xsD8LAJPtEj_IC_iNwSQo7Sj5gP3wsPvTfIqM3sFD_S7xXIsr)） |
| **M5 Ultra** | 64–80 核 | — | ~41.0+ (80 核) | **1.2 TB/s** | **有 / 有** | **~329,000+** | 四芯封装（Quad-die）（[Apple](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQH4keKgmOlKZwn54L0IMUIsEPEQn6r4L1SMovWnz4MiC9CliLoyrFFmjS6TrRIEixB-J8DyVYN9Z0hKG716R7QnY6l4-VZYsHKZQp6k250uTgOfm2cT_YZ_k9BfYx8sQ9d4eHqF6J2iOUhvYoWKvzRIN4vCNajObG5CEPC1X2qwGhn09aPUGioEHGUak2H6kF-y5QbB2ZSzJOsUuoZjHZkjyXIyU4g6_9-L6Fc=)） |
| **M6** (Base) | **最高 12 核** | — | — | — | **有 / 有** | — | **2nm 工艺**；每核含 Neural Accelerator，峰值 AI 算力较 M5 +30%，几何吞吐 +50%，双 16 核 NPU（[MacSales](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQEUdtjEtxeayJcXrqxb7rs1INk6cWRq_V4nCOBSnNleSNve6tO2WsxO92pDQrWDOe3dNRI6b33FaE5FR0NuW1K59dWjZhY7SmUU_LeutHrhBmJhvZ6qoKIQkTG2K0_UL3GxVoW5UeQcb7PQoO2TZWWfr96JEQ6TCbxyJs74SZDj_-mOi5ttNf__FJHd6_sz_onS0LiIvOCRhPn3)、[PCMag](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHSPZMLzk2ZJy4OrPG_kRpIC8zrsFrbjzNdCMnbQq-9STVkx86raOqMi9KUlnezNlnWF3Fh90s6lvJIsz8yUqXFXWKOs4fW0I2hZN_msicZ-KITzHHxmjpTt6cbAaxPB5s44jCOjnZBsif2J1LAEKuUdv-f1f8hj0wASBk4tijwp8cj36M=)） |

---

## 二、M5 GPU 中的 Neural Accelerator 作用（对视频 Shader 的意义）

1. **硬件定位**：从 M5 开始，Apple 在**每个 GPU 核心内部集成了专用 Neural Accelerator**（类比 NVIDIA Tensor Cores），与独立的 16 核 Neural Engine（NPU）区分开来（[CPU-Monkey](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQG-VkEaaN7O5NeKGPp8cKG8bgyazavcY6AbI4jq1RLUZ1mBaQAIBo2DT6bp9KtNnlVa0iQDYlQN7FGNd27WSxiz1NrhsQwRRJO7m0iiy95egG7TyErrzH87nivH8pSbHG0ViwnNLClQfmL6ZT9L)、[Notebookcheck](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGyZAocPBQl26sLf8whSMhw27YCoT4-Cr1UPgj3tqjXkPj-sHbgZ_x-0cpJhiTT4FNPtKeS9c8Lypnqs_pte6vvs5F6cuX0wH6oTcSlWcHN0fNprq986lXUyX_-w_MJM24Rs1_Xnp8SlYI7aQEdo1sh1ySZDastaGK6ks0xzQsaNizzfxg=)）。
2. **对传统视频 Shader vs AI Shader 的区分**：
   - **传统像素/计算 Shader（如色彩空间转换、卷积滤波、传统缩放、传统粒子）**：依然主要受限于 **FP32 ALU 吞吐 + 显存带宽**，M5 的 FP32 峰值（~4.2 TFLOPS）相比 M3/M4 同核数提升温和。
   - **AI/矩阵类 Shader（如 Metal 4 Tensor 管线、AI 超分/降噪、MetalFX、本地 LLM/MLX 推理）**：Neural Accelerator 可直接卸载矩阵乘加运算，带来远超纯 FP32 比例的代际跃升。
3. **动态缓存（Dynamic Caching，M3 及以后）**：动态按需分配片上局部内存（Local Memory），显著提升寄存器/共享内存压力大的复杂视频后处理 Shader 的实际硬件利用率。

---

## 三、MacBook Air M5（8 核 vs 10 核 GPU）差异与无风扇降频实测

根据 **Notebookcheck** 对 MacBook Air M5（8 核与 10 核 GPU）及同芯片 MacBook Pro 14 M5 的对比评测（[Notebookcheck 对比评测](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGQ7G-eUzI0P1cMX9h307zidBby6C5eeveaIa6vr_OzOOx5YB_v3OTtCSrQrUPxcWDdFIXWJSeTVkq-6ViH0S-zpJhbDHz6f6wZvXJf8KHRaFaCVeyBzHWeGhowAWyQToS2zRSlmylZX1pPJQJtB-Up5kZorq0bOHn9SMVjYJIyRwmiQfRf1kzsyP968q-L33qZfcy248OvlknhhGtYojZOO4jbTq9qxoc6JcNt0gAsO-k_09QmsaSBDVNPp67tQkZhrCgZ6lio9TFHoTuN0uUI-9Yr)、[Air 13 评测](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQESSDcLFwEpH2ks6KHNr302VPIONLe86krbrPr7yn8ct_ZKEmKzlA1jluiFNj4DXwZ-VHrDuk4gbNh9dIJhE5L72c_1fLGWNm5maGzoYdiDzaKZz3JQTw_vX2vrR5IWg2HpeHGuGsyTHogJ0OT3-wjW8Utm1NOuXrwsHipLOF4KBrtW74Yvo7GzUP-DtizvtDcF5GBzTqojj11kInFNQ51q31kqMTGdjo0MX_diRLAR9lpYoP9FtKE=)、[Air 15 评测](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQGhxLbDxcpJCmeieIIz8qCubM_LrPZK6w6pEi8SXQ4bUvQg7dROo-jvnxxT8RZR-Of6dVZ7OGtLtSRhqPyZd-PLfmBU-mx6c58jNmblY_0_GDRTHHgv6mqp4hXm9XN1vdl_oZN8BM99Q4WFlPnu0H83DLLI4dr5qGnQYfqrj4gXO186ytMhYuTWNZ03vbMhhmGYdcxbaebAMeJpcJsJ3KI0uEFn2gicxb3gDzm4ZRFS)）：

1. **8 核 vs 10 核配置分布**：
   - 入门版 MacBook Air 13" M5 为 **8 核 GPU**；高配 13" 与全部 15" 机型为 **10 核 GPU**。
   - **短时突发（Burst）**：10 核在 3DMark Steel Nomad、短时视频导出/特效渲染中按核心比例领先（约 +20%~25%）（[Notebookcheck GPU 基准](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQHIERuwSjbGLn-mRQ7hQgC2Xm0kT-QRtzGFJJyo0YMLDi8jZq5awPuuxjcQjRsBRTGO1UKNBgyFqxwlDls0SlV6xRpnqiuW81zdUzkhtFJ8FS-_XN-mo4hU-ApFb8sfiZ-jvUwqtNG47GgmyKQMH1kuVk1RkHzLKmUSo7fa0BKaNAwsxFQ=)）。
2. **无风扇持续功耗墙（Thermal Throttling）**：
   - **持续稳态功耗**：MacBook Air M5 在持续满载下会被被动散热限制在 **7W ~ 9W**；而同芯片主动风扇散热的 MacBook Pro 14 M5 可持续维持 **~20W–27.5W**。
   - **实测性能落差**：在《赛博朋克 2077》（1200p + MetalFX）持续负载下，Air M5 降频至 ~9W 跑出 **54 FPS**，而 Pro 14 M5 在 ~20W 下跑出 **76 FPS** —— **持续重负载下无风扇 Air 相比同芯片 Pro 存在约 29%–40% 的性能落差**（即 Pro 比 Air 高约 40%，Air 约为 Pro 持续性能的 70%）。
   - **8 核 vs 10 核在持续负载下的收敛**：由于受限于同一被动散热上限（7W–9W），长时间满载时 8 核与 10 核的差距会明显收窄（10 核因同功耗下可运行在更低电压/频率甜点，仍保持小幅优势，但远小于标称的 25%）。

---

## 四、各机型屏幕原生像素分辨率（用于视频 Shader 像素填充率换算）

Apple 现代 MacBook 全系采用 16:10 比例，macOS 默认以 HiDPI 渲染，**全屏视频 Shader 实际处理的物理像素数如下**（[Notebookcheck 屏幕实测](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQE0VOwDce3b96klhpm0_nPu3qgitXUUysm-EK4R9t0TFUZrMAD1Yova7wEYzak_jX7QWGk0lM1bsgFmSg-xOcq2TYlTakvCoM0YTxc2p-goSpJYhGBKuBSxtKJ9R7pC4TUM-X7Qv4OpccznOLCAtUJAYaPf9VJU5WbzNrkieG7OaYgeTXBN)、[Air 13 规格](https://vertexaisearch.cloud.google.com/grounding-api-redirect/AUZIYQE2VPibNL080769XaTxCuT3NgilGJTa_4WwtwZMcHv5wha9GVp20jQskF0lgs6GFWzYgJRGZf0aFg1c5Bu6JIv5gSpXhusXuXz8V5y58kpnCb-gA99YzzfH2fX8D_MK9tz0msi0W-fJLU-_LXS3LFdxZp0We0veLgeeypVPXe1w1SM=)）：

| 机型 | 屏幕尺寸 | 原生像素分辨率 | 总像素数 (百万像素) | 相对 Air 13" 像素倍率 | PPI |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **MacBook Air 13"** (M2–M5) | 13.6" | **2560 × 1664** | 4.26 MP | **1.00×** | ~225 |
| **MacBook Air 15"** (M2–M5) | 15.3" | **2880 × 1864** | 5.37 MP | **1.26×** | ~224 |
| **MacBook Pro 14"** (M1–M6) | 14.2" | **3024 × 1964** | 5.94 MP | **1.39×** | ~254 |
| **MacBook Pro 16"** (M1–M6) | 16.2" | **3456 × 2234** | 7.72 MP | **1.81×** | ~254 |

---

## 五、跨芯片视频 Shader 负载换算实操建议与避坑点

1. **主流换算基准（推荐）**：
   - **传统像素/滤镜 Shader**：优先按 **`GPU 核心数 × 持续散热系数（Air 取 0.70，Pro 取 1.00） ÷ 目标屏幕总像素数`** 估算，再核对统一内存带宽是否成为瓶颈（Base 100–153 GB/s vs Pro 200–307 GB/s vs Max 400–614 GB/s）。
   - **AI/超分/降噪类 Shader**：M5/M6 与 M1–M4 不可按 FP32 线性换算，M5+ 需单独评估 Metal 4 Tensor / Neural Accelerator 路径。
2. **常见坑点**：
   - **勿用 Geekbench Metal 单次跑分直接推算 Air 持续视频播放负载**：Geekbench 属短时突发测试，无法反映 MacBook Air 无风扇 5–10 分钟后跌至 7W–9W 的热降频。
   - **HiDPI 逻辑分辨率陷阱**：macOS 缩放挡位（如非整数倍缩放）会导致系统先渲染到更高的离屏缓冲再下采样，实际 Shader 像素负载可能高于屏幕原生像素。

---

=== CHANNEL: codex (OpenAI ChatGPT Personal Subscription (Server-side web_search)) ===
# Apple Silicon GPU 规格与视频 shader 换算笔记

截至 **2026 年 11 月 30 日**，M5 Pro、M5 Max 和基础款 M6 均已发布。用于视频 shader 换算时，优先比较**相同内部渲染分辨率下、机器热稳定后的 GPU 帧时**。M5 Air 就是一个例子：13 英寸同机身的 10 核版在 Geekbench Metal 中比 8 核版快约 **7.8%**，而两个尺寸的 Air 在持续图形压力测试中分别掉了约 **18%** 和 **23%**。[Apple M5 Pro／Max 发布稿](https://www.apple.com/newsroom/2026/03/apple-debuts-m5-pro-and-m5-max-to-supercharge-the-most-demanding-pro-workflows/) · [Apple M6 发布稿](https://www.apple.com/newsroom/2026/10/apple-introduces-the-new-14-inch-macbook-pro-with-m6/) · [Geekbench Mac 榜](https://browser.geekbench.com/mac-benchmarks/) · [Notebookcheck Air 13](https://www.notebookcheck.net/Insane-performance-and-efficiency-without-fans-Apple-MacBook-Air-13-M5-Entry-Review.1242707.0.html) · [Notebookcheck Air 15](https://www.notebookcheck.net/Apple-MacBook-Air-15-M5-Review-Very-powerful-fanless-and-without-competition.1244905.0.html)

## 1. GPU 规格

GPU 核数与带宽列采用 Apple 标称口径，斜线表示对应配置。频率与 FP32 列**单独标注**。`待核`表示本轮未取得可追溯到该 SKU 的可靠最高频率或普通 shader FP32 数据。

| 芯片 | GPU 核数 | 统一内存带宽 GB/s | GPU 最高频率 MHz | 普通 GPU FP32 峰值 TFLOPS | 核数与带宽来源 |
|---|---:|---:|---:|---:|---|
| M1 | 7／8 | 约 68 | 1,278，第三方 | ≈2.29／**2.6**，8 核为 Apple 公布值 | [Apple M1 概览](https://www.apple.com/euro/business/mac/pdf/Apple-at-Work-M1-Overview.pdf) |
| M1 Pro | 14／16 | 200 | 约 1,296，第三方 | ≈4.64／5.31 | [Apple M1 Pro／Max](https://www.apple.com/newsroom/2021/10/introducing-m1-pro-and-m1-max-the-most-powerful-chips-apple-has-ever-built/) |
| M1 Max | 24／32 | 400 | 约 1,296，第三方 | ≈7.96／10.62 | [Apple M1 Pro／Max](https://www.apple.com/newsroom/2021/10/introducing-m1-pro-and-m1-max-the-most-powerful-chips-apple-has-ever-built/) |
| M2 | 8／10 | 100 | 约 1,398，第三方 | ≈2.86／**3.6**，10 核为 Apple 公布值 | [Apple M2](https://www.apple.com/newsroom/2022/06/apple-unveils-m2-with-breakthrough-performance-and-capabilities/) |
| M2 Pro | 16／19 | 200 | 待核 | ≈5.7／6.8 | [Apple M2 Pro／Max](https://www.apple.com/newsroom/2023/01/apple-unveils-m2-pro-and-m2-max-next-generation-chips-for-next-level-workflows/) |
| M2 Max | 30／38 | 400 | 待核 | ≈10.7／13.6 | [Apple M2 Pro／Max](https://www.apple.com/newsroom/2023/01/apple-unveils-m2-pro-and-m2-max-next-generation-chips-for-next-level-workflows/) |
| M3 | 8／10 | 100 | 待核 | ≈3.3／4.1，低置信 | [Apple M3 系列](https://www.apple.com/newsroom/2023/10/apple-unveils-m3-m3-pro-and-m3-max-the-most-advanced-chips-for-a-personal-computer/) |
| M3 Pro | 14／18 | 150 | 待核 | ≈5.8／7.4，低置信 | [Apple M3 系列](https://www.apple.com/newsroom/2023/10/apple-unveils-m3-m3-pro-and-m3-max-the-most-advanced-chips-for-a-personal-computer/) |
| M3 Max | 30／40 | 300／400 | 待核 | 40 核公开估值约 **14.2–16.4**，口径待核 | [Apple Mac 机型对照](https://www.apple.com/mac/compare/) |
| M4 | 8／10 | 120 | 待核 | ≈3.7／4.6 | [Apple M4 系列](https://www.apple.com/newsroom/2024/10/apple-introduces-m4-pro-and-m4-max/) · [Apple Mac 机型对照](https://www.apple.com/mac/compare/) |
| M4 Pro | 16／20 | 273 | 待核 | 20 核公开估值约 **8.3–9.2**，口径待核 | [Apple M4 系列](https://www.apple.com/newsroom/2024/10/apple-introduces-m4-pro-and-m4-max/) |
| M4 Max | 32／40 | 410／546 | 待核 | ≈14.7／18.4，低置信 | [Apple M4 系列](https://www.apple.com/newsroom/2024/10/apple-introduces-m4-pro-and-m4-max/) · [Apple Mac 机型对照](https://www.apple.com/mac/compare/) |
| M5 | 8／10 | 153 | 待核 | ≈4.6／5.7，低置信 | [Apple MacBook Air 规格](https://www.apple.com/macbook-air/specs/) |
| M5 Pro | 16／20 | 307 | 待核 | ≈9.1／11.4，低置信 | [Apple MacBook Pro 规格](https://www.apple.com/macbook-pro/specs/) |
| M5 Max | 32／40 | 460／614 | 待核 | ≈18.2／22.8，低置信 | [Apple MacBook Pro 规格](https://www.apple.com/macbook-pro/specs/) |
| M6 | 12 | 最高 170 | 待核 | 待核 | [Apple M6 芯片](https://www.apple.com/uk/newsroom/2026/08/apple-introduces-m6-and-m5-ultra-for-a-big-leap-in-performance-and-ai-compute/) · [Apple 14 英寸 M6 MacBook Pro](https://www.apple.com/newsroom/2026/10/apple-introduces-the-new-14-inch-macbook-pro-with-m6/) |

- **【一手实证】频率与算力的证据边界。** 早期频率可参考 AnandTech 的 M1 Pro／Max 芯片分析，以及 M1／M2 的公开规格汇编。另一个可复查的例子是 `maderix/apple-gpu-dvfs` 在 M4 上测得特定 Metal 矩阵乘约 **3.4 TFLOPS**，以约 **4.6 TFLOPS** 为理论峰值。微基准的实际吞吐会随内核改变。Geekbench 机型名称里的 `@ 4.x GHz` 是 **CPU** 频率。[AnandTech M1 Pro／Max 分析](https://www.anandtech.com/show/17024/apple-m1-max-performance-review) · [频率规格汇编](https://fr.wikipedia.org/wiki/Apple_silicon) · [maderix/apple-gpu-dvfs](https://github.com/maderix/apple-gpu-dvfs) · [Geekbench Mac 榜](https://browser.geekbench.com/mac-benchmarks/)
- **【推断/待核实】表中的 `≈` 是理论估值。** 早期部分数值按每核 128 条 FP32 lane、每次 FMA 计两次浮点操作推算。较新代的低置信数值来自公开算力估值，部分小核数 SKU 按比例折算。公开资料对 M3 Max、M4 Pro 的估值存在差异，因此保留区间。M6 Pro／Max 的发布本轮未找到 Apple 官方证据。[M1 官方架构与吞吐](https://www.apple.com/euro/business/mac/pdf/Apple-at-Work-M1-Overview.pdf) · [huggingface/huggingface.js 算力估值](https://github.com/huggingface/huggingface.js/blob/main/packages/tasks/src/hardware.ts) · [jangq-ai/jangq 对照数据](https://github.com/jangq-ai/jangq/blob/main/research/05-apple-metal-gpu-computing.md) · [Apple M6 发布稿](https://www.apple.com/newsroom/2026/10/apple-introduces-the-new-14-inch-macbook-pro-with-m6/)
- **【一手实证】硬件光追和 Dynamic Caching 自 M3 系列引入。** M1、M2 系列没有这两项 GPU 硬件特性。M3、M4 各档均支持两项。M5 各档配备第三代光追和第二代 Dynamic Caching。M6 官方也确认支持第三代光追及 Dynamic Caching。[Apple M3 GPU 架构](https://www.apple.com/newsroom/2023/10/apple-unveils-m3-m3-pro-and-m3-max-the-most-advanced-chips-for-a-personal-computer/) · [Apple M4 GPU 架构](https://www.apple.com/newsroom/2024/10/apple-introduces-m4-pro-and-m4-max/) · [Apple M5](https://www.apple.com/newsroom/2025/10/apple-unleashes-m5-the-next-big-leap-in-ai-performance-for-apple-silicon/) · [Apple M5 Pro／Max](https://www.apple.com/newsroom/2026/03/apple-debuts-m5-pro-and-m5-max-to-supercharge-the-most-demanding-pro-workflows/) · [Apple M6](https://www.apple.com/newsroom/2026/10/apple-introduces-the-new-14-inch-macbook-pro-with-m6/)
- **【一手实证】M5 的 Neural Accelerator 位于每个 GPU 核心内**，用于支持的神经网络矩阵与张量运算，通过 Metal 4 Tensor API、Core ML 或 Metal Performance Shaders 等软件路径使用。它与独立的 16 核 Neural Engine 是两套硬件。**【推断/待核实】** 普通色彩变换、卷积、纹理采样或合成 shader 的换算系数应从其自身的 GPU 帧时取得。Apple 宣传的 AI 峰值增幅适用于其指定的 AI 路径。[Apple M5 发布与测试脚注](https://www.apple.com/newsroom/2025/10/apple-unleashes-m5-the-next-big-leap-in-ai-performance-for-apple-silicon/) · [Apple Metal 功能表](https://developer-mdn.apple.com/metal/Metal-Feature-Set-Tables.pdf)

## 2. M5 MacBook Air 8 核／10 核与持续性能

| 机型 | GPU | Geekbench 6 Metal 机型榜 | Notebookcheck Steel Nomad Light 持续压力测试 |
|---|---:|---:|---|
| Air 13 入门款 | 8 核 | 65,600 | 性能约下降 **18%** |
| Air 13 高配 | 10 核 | 70,697 | 本轮未取得同机身、同条件的循环结果 |
| Air 15 | 10 核 | 71,105 | 性能约下降 **23%** |
| Pro 14 基础 M5 | 10 核 | 72,846 | 此处仅列 Metal 榜分数 |

**【一手实证】** 13 英寸 Air 提供 8／10 核，15 英寸 Air 配 10 核。两档 Air 均为 10 核 CPU、153 GB/s 带宽，采用无风扇设计。表中 18% 和 23% 是两个整机样本的循环**性能降幅**，评测摘要未给出对应的 GPU MHz 降幅。两个 Notebookcheck 样机的尺寸与配置也不同。[Apple Air 规格](https://www.apple.com/macbook-air/specs/) · [Geekbench 6 Metal 机型榜](https://browser.geekbench.com/mac-benchmarks/) · [Notebookcheck Air 13 原始评测](https://www.notebookcheck.net/Insane-performance-and-efficiency-without-fans-Apple-MacBook-Air-13-M5-Entry-Review.1242707.0.html) · [Notebookcheck Air 15 原始评测](https://www.notebookcheck.net/Apple-MacBook-Air-15-M5-Review-Very-powerful-fanless-and-without-competition.1244905.0.html)

**【一手实证】** 同一 Geekbench 6 Metal 榜的其他整机参考值为 M1 Max 16 英寸 **108,837**、M2 Pro 19 核 **82,857**、M3 Pro 18 核 **77,201**、M3 Max 40 核 **166,620**、M4 Pro 20 核 **115,308**、M4 Max 40 核 **205,965**、M5 Pro 20 核 **136,355**、M5 Max 40 核 **239,262**、M6 14 英寸 **90,430**。跨机型比较应使用榜上同一测试版本和 **Metal** 栏。[Geekbench 6 Metal 机型榜](https://browser.geekbench.com/mac-benchmarks/)

## 3. 屏幕原生分辨率

| 机型 | 原生分辨率 | 每帧像素 | 来源 |
|---|---:|---:|---|
| Air 13，M1 旧机身 | 2560 × 1600 | 4.10 M | [Apple Air M1 技术规格](https://support.apple.com/en-us/111883) |
| Air 13.6，M2–M5 机身 | 2560 × 1664 | 4.26 M | [Apple Air 技术规格](https://www.apple.com/macbook-air/specs/) |
| Air 15.3 | 2880 × 1864 | 5.37 M | [Apple Air 技术规格](https://www.apple.com/macbook-air/specs/) |
| Pro 14.2，Liquid Retina XDR | 3024 × 1964 | 5.94 M | [Apple Pro 技术规格](https://www.apple.com/macbook-pro/specs/) · [14 英寸 M6 发布稿](https://www.apple.com/newsroom/2026/10/apple-introduces-the-new-14-inch-macbook-pro-with-m6/) |
| Pro 16.2，Liquid Retina XDR | 3456 × 2234 | 7.72 M | [Apple Pro 技术规格](https://www.apple.com/macbook-pro/specs/) |
| Pro 14.2，2026 PROLED XDR | 3024 × 1986 | 6.01 M | [Apple PROLED XDR 技术规格](https://www.apple.com/nz/macbook-pro/proled-xdr-display/specs/) |
| Pro 16，2026 PROLED XDR | 本轮未核得 16 英寸原生值 | — | [Apple PROLED XDR 技术规格](https://www.apple.com/nz/macbook-pro/proled-xdr-display/specs/) |

**【推断/待核实】** 如果全屏 pass 确实按面板原生像素执行，同帧率时 Air 15 比 Air 13.6 多处理约 **26%** 的像素，Pro 16 Liquid Retina XDR 比 Pro 14 多约 **30%**。运行时应读取实际 drawable 或离屏纹理尺寸。视频源像素、Retina 逻辑点与 shader 实际处理的像素可能各不相同。[Apple Air 技术规格](https://www.apple.com/macbook-air/specs/) · [Apple Pro 技术规格](https://www.apple.com/macbook-pro/specs/)

## 4. 换算方法与可复查项目

| 方法 | 适用场景 | 已知边界 |
|---|---|---|
| **目标 shader 的持续 GPU 帧时** | 直接换算视频效果吞吐。固定输入、纹理格式、pass 数和内部像素，比较热稳定后的 GPU 毫秒数 | 分开记录 GPU pass 与包含视频解码、显示同步的端到端帧时。Air 的短跑和循环表现存在实测差距。[Notebookcheck Air 13](https://www.notebookcheck.net/Insane-performance-and-efficiency-without-fans-Apple-MacBook-Air-13-M5-Entry-Review.1242707.0.html) · [Notebookcheck Air 15](https://www.notebookcheck.net/Apple-MacBook-Air-15-M5-Review-Very-powerful-fanless-and-without-competition.1244905.0.html) |
| **Geekbench 6 Metal 比值** | 缺少目标设备时，为不同配置做首轮排序 | 综合计算分数可以给估算一个起点。纹理访问、缓存命中和同机持续负载需要单独验证。[Geekbench 6 Metal](https://browser.geekbench.com/mac-benchmarks/) |
| **FP32 或带宽比值** | 已确认偏算术时参考普通 FP32，已确认偏大纹理读写时参考统一内存带宽 | 两个数字都是峰值口径。内存由整机共享，GPU 核数增加也可能同时改变内存带宽，例如 M5 Max 32／40 核是 460／614 GB/s。[Apple M5 MacBook Pro 规格](https://www.apple.com/macbook-pro/specs/) · [Apple M 系列 HPC 微基准论文](https://arxiv.org/abs/2502.05317) |

- **`maderix/apple-gpu-dvfs`** 提供 GPU 频率档位、功耗和 Metal 微基准，可用于核对高频档与持续运行频率。[GitHub](https://github.com/maderix/apple-gpu-dvfs)
- **`JialiangFan/mac_tflops`** 提供可复跑的 Mac 算力测量，适合比较 FP32 内核的实际吞吐。[GitHub](https://github.com/JialiangFan/mac_tflops)
- **`ggml-org/llama.cpp`** 的 Apple Silicon 实测记录适合核对张量路径与内存带宽对 LLM 的影响，适用对象是模型推理。[GitHub 实测记录](https://github.com/ggml-org/llama.cpp/discussions/4167)

---

=== CHANNEL: github_audit (GitHub API Second-Pass Repo Verifier) ===
## 二阶段核验：各路提及 GitHub 仓库的真实热度与维护状态
- **[RunanywhereAI/wally](https://github.com/RunanywhereAI/wally)** — 🔥 主流高热验证 (1571⭐, 近11天活跃) · 最近推送: `2026-11-18` · `未归档` · Issues: 22 · 简介：Get up and running with GLM-5.3-flash, DeepSeek, Gemma and other open source frontier models.
- **[JoAz111/Phosphor](https://github.com/JoAz111/Phosphor)** — ⚠️ 极冷门未验证 (16⭐, 近132天活跃；星数过低，警惕玩具项目或效果不佳) · 最近推送: `2026-07-19` · `未归档` · Issues: 2 · 简介：A native macOS video player that rebuilds every frame as light on a CRT.
- **[mps-ddp/mccl](https://github.com/mps-ddp/mccl)** — ⚠️ 极冷门未验证 (13⭐, 近12天活跃；星数过低，警惕玩具项目或效果不佳) · 最近推送: `2026-11-17` · `未归档` · Issues: 2 · 简介：metal collective communication library (pytorch DDP)
- **[maderix/apple-gpu-dvfs](https://github.com/maderix/apple-gpu-dvfs)** — 🌱 近期高潜新秀 (74⭐, 日均+0.76⭐, 近30天活跃) · 最近推送: `2026-10-30` · `未归档` · Issues: 1 · 简介：Apple Silicon GPU DVFS reverse engineering: voltage corners, CLPC frequency control, Metal benchmarks
- **[huggingface/huggingface.js](https://github.com/huggingface/huggingface.js)** — 🔥 主流高热验证 (2621⭐, 今日活跃) · 最近推送: `2026-11-29` · `未归档` · Issues: 484 · 简介：Use Hugging Face with JavaScript
- **[jangq-ai/jangq](https://github.com/jangq-ai/jangq)** — ⚠️ 极冷门未验证 (12⭐, 近27天活跃；星数过低，警惕玩具项目或效果不佳) · 最近推送: `2026-11-02` · `未归档` · Issues: 3 · 简介：JANG — Adaptive Mixed-Precision Quantization + Runtime for Apple Silicon
- **[JialiangFan/mac_tflops](https://github.com/JialiangFan/mac_tflops)** — ⚠️ 极冷门未验证 (0⭐, 近252天活跃；星数过低，警惕玩具项目或效果不佳) · 最近推送: `2026-03-21` · `未归档` · Issues: 0 · 简介：无
