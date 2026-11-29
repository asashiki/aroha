# 大河李斯特（Tigerest）硬核看番教程 · 核心播放技术与参考索引

> **来源说明**：精选自 B 站 UP 主 **大河李斯特视频工作室（UID 12562485）** 的 67 条播放与资源相关视频（完整 67 条台账见 Notion `📁 文档 → 🎬 Aroha｜播放器研究 → 大河李斯特｜播放与资源相关视频 67 条`）。
> **本文件用途**：提取其中与 **mpv 渲染链路、Shader 滤镜、缩放/去色带/抖动算法、补帧原理、FFmpeg 处理及媒体库组网** 直接相关的核心期数与开源工具链，供本地 Agent 编写《Aroha 画质与 Shader 视觉百科图鉴》及设计预设配方时参考。

---

## 一、 核心播放技术与画质链路（16 期重点）

| 期数 / 标题 | 发布日期 | B 站 BV 号与链接 | 核心知识点与附带资产 |
| :--- | :--- | :--- | :--- |
| **【大河影院】消耗 80 亿 token，我们自己做了一个播放器！** | 2026-11-04 | [BV1UGxU6UEL4](https://www.bilibili.com/video/BV1UGxU6UEL4/) | `Tigerest Theater` 发布；整合 Emby/Jellyfin、mpv、弹幕与一起看；开源仓库：`https://github.com/Tigerest/Tigerest-Theater`。 |
| **【看番教程 50】一个文件就可以改变视频效果？超详细 shader 滤镜科普教程（mpv 滤镜篇）** | 2026-11-03 | [BV1de4T6jEcd](https://www.bilibili.com/video/BV1de4T6jEcd/) | mpv 渲染链路中对画面影响最显著的 **GLSL Shader 滤镜机制**（Anime4K、超分、线条修复、挂载顺序与性能损耗）。 |
| **【看番教程 48】草履虫也能学会的视频基础知识，MPV 画质链路完全解析** | 2026-05-08 | [BV1pkdTBAE9k](https://www.bilibili.com/video/BV1pkdTBAE9k/) | **缩放算法（scale / cscale / dscale）、去色带（Deband）、抖动算法（Dither）** 的底层原理与实战 `mpv.conf` 注释配置。 |
| **【看番教程 47】找回玩乐高的乐趣！！UI 自定义、弹幕插件，mpv 保姆级入门教程** | 2026-04-17 | [BV14TdiBSE3k](https://www.bilibili.com/video/BV14TdiBSE3k/) | mpv 本体、`mpv.net`、`uosc` 极简 UI 脚本与 `uosc_danmaku` 弹幕插件挂载机制。 |
| **【看番教程 41】别再这样给文件转格式了！一秒换格式！FFmpeg 保姆教程** | 2025-04-15 | [BV1SjdoY9Erj](https://www.bilibili.com/video/BV1SjdoY9Erj/) | 容器封装（MKV/MP4）无损换壳、音轨字幕流抽取与 `FFBox` 图形化参考。 |
| **【看番教程 09】如何挑选合适你的观影显示器，显示器相关基础科普** | 2023-06-23 | [BV1aX4y1i7ba](https://www.bilibili.com/video/BV1aX4y1i7ba/) | 面板色域、对比度、HDR 与显示链路匹配。 |
| **【看番教程 08】HDR？画质修复？地表最强渲染器 MadVR 的使用方法** | 2023-06-16 | [BV1EX4y147r7](https://www.bilibili.com/video/BV1EX4y147r7/) | HDR 色调映射（Tone Mapping）与传统 PC 端高质量渲染器调校逻辑。 |
| **【看番教程 07】就要补帧就要补帧就要补帧就要补帧** | 2023-06-09 | [BV1hu4y1d7FA](https://www.bilibili.com/video/BV1hu4y1d7FA/) | 动画一拍二/一拍三的特性、补帧伪影成因、运动向量网格与换场混合策略（SVP vs RIFE 对照背景）。 |
| **【看番教程 06】如何最大化提升播放器视频画质？** | 2023-06-02 | [BV1Lg4y1F7sy](https://www.bilibili.com/video/BV1Lg4y1F7sy/) | 解码器（LAV）与渲染器基础链路。 |
| **【看番教程 05】视频播放器需要怎么设置才能达到最佳画质？** | 2023-05-26 | [BV19P411Q78C](https://www.bilibili.com/video/BV19P411Q78C/) | PotPlayer / mpv / MPC 横向对比：为什么大众播放器默认预设会劣化画质，以及“整洁 UI + 科学底层预设”的价值。 |
| **【看番教程 04】视频播放器究竟是啥？硬盘里的视频是怎样显示到显示器上的？** | 2023-05-19 | [BV1Uh411w7my](https://www.bilibili.com/video/BV1Uh411w7my/) | **核心产品理念共鸣**：“这些滤镜与渲染链路原本根本就不该让普通用户去苦学配置，而是做播放器的人自己该解决好的问题，用户的工作就应该是一键播放。” |
| **【看番教程 03】网上资源那么多，我该如何去分辨他们的类型？** | 2023-05-12 | [BV1ya4y1378K](https://www.bilibili.com/video/BV1ya4y1378K/) | BDrip / WebDL / 压制组命名规范、码率与画质的非线性关系（可用于 Aroha「开播智能识片源」的特征分类器设计）。 |
| **【看番教程 02】视频压缩、色度半采样、视频中的高低频** | 2023-05-05 | [BV1FM41137MM](https://www.bilibili.com/video/BV1FM41137MM/) | `YUV420P` vs `YUV444`、`8bit` vs `10bit`、色度升频（`cscale`）与高频线条伪影原理。 |
| **【看番教程 01】视频格式与基础参数科普** | 2023-04-28 | [BV1Ug4y1L7aK](https://www.bilibili.com/video/BV1Ug4y1L7aK/) | 分辨率、帧率、编码格式（H.264 / HEVC / AV1）基础。 |
| **144？240Hz？这么高的刷新率人眼真的感受得出来吗？** | 2020-03-30 | [BV1P7411S71x](https://www.bilibili.com/video/BV1P7411S71x/) | 刷新率与帧率整除关系、采样保持模糊（Sample-and-Hold）。 |
| **这才是顶级的看番体验！！【硬核二次元必修的看番姿势】** | 2020-01-08 | [BV1qJ41157Go](https://www.bilibili.com/video/BV1qJ41157Go/) | 早期硬核看番调校起点。 |

---

## 二、 补帧与画质挑战样片经验（用于挑选 Aroha 验收测试片源）

从 UP 主早期制作的 4K120Hz 补帧样片简介（`BV1rg4y1q7d5`、`BV1vV411r7ry`、`BV1MC4y1a7mc`）中提取的**典型动画测试场景特征**：

1. **简单平动/低伪影基准**：《轻音少女！剧场版》OP —— 色彩明快、平动镜头多，适合检验基础补帧流畅度。
2. **中等复杂度场景**：《轻音少女！》ED1《Don't say "lazy"》—— 需观察暗部色带（Deband）与快速切镜（Scene Change）时的相邻帧混合是否自然。
3. **地狱级补帧压力测试**：《轻音少女！》第二季 OP1《GO! GO! MANIAC》—— 极高速不规则运动与频繁频闪分镜，是检验 RIFE 伪影控制与动画“一拍N”节奏保持能力的绝佳高压样片。

---

## 三、 媒体服务器、刮削规范与周边生态（15 期精选概览）

- **Docker 媒体库与自动追番入库**：
  - 看番教程 46（[BV14d19BCE8o](https://www.bilibili.com/video/BV14d19BCE8o/)）：Docker 搭建家用动漫看片服务器；
  - 看番教程 16（[BV1gu4y1z75W](https://www.bilibili.com/video/BV1gu4y1z75W/)）：全自动追番入库与 `embyExternalUrl` 拉起第三方本地播放器机制；
  - 看番教程 15（[BV12u411H7ya](https://www.bilibili.com/video/BV12u411H7ya/)）：番剧文件命名规范化、硬链接（`TorrentHardLinkHelper` / `FileBot`）与 Emby 刮削规则；
  - 看番教程 14（[BV1ZP411z7pb](https://www.bilibili.com/video/BV1ZP411z7pb/)）：Emby / Jellyfin 媒体服务器基础架构。
- **关键开源组件链接汇总**：
  - `mpv`：<https://github.com/mpv-player/mpv>
  - `uosc`：<https://github.com/tomasklaen/uosc>
  - `uosc_danmaku`：<https://github.com/Tony15246/uosc_danmaku>
  - `Anime4K`：<https://github.com/bloc97/Anime4K>（高级 GLSL 说明：`md/GLSL_Instructions_Advanced.md`）
  - `ArtCNN`：<https://github.com/Artoriuz/ArtCNN>
  - `Practical-RIFE`：<https://github.com/hzwer/Practical-RIFE>
  - `rife-metal`：<https://github.com/cinemore/rife-metal>
