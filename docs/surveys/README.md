# 第一阶段大调查 · 交付索引与接手说明

> **2026-12-05 更正：** 本文中关于 RIFE 补帧的结论已作废（短测误判，且漏掉了苹果系统自带的补帧接口）。补帧路线以 [`docs/APPLE_NATIVE_CHECK.md`](../APPLE_NATIVE_CHECK.md) 为准。


> 2026-11-29 · Mac 本机 Agent（Claude）· MacBook Air M5 / 16GB / 60Hz · mpv 0.42.0 / libplacebo 7.387 / MoltenVK 1.4.2

## 目标
完成第一阶段的三个调研课题，并给出带实测对比图的《画质与 Shader 视觉百科图鉴》，供主人拍板后进入第二阶段 Demo。

## 交付物
| 文件 | 内容 |
|---|---|
| [`phase1-survey.md`](phase1-survey.md) | 主报告：竞品 UI / 缓存、macOS 集成路线、身份中枢数据源、字幕、Bangumi、决策清单 |
| [`shader-encyclopedia.md`](shader-encyclopedia.md) | 画质图鉴：缩放器 / 抗振铃 / Anime4K / ArtCNN / RAVU / FSRCNNX / 去色带，附实测数据和对比图 |
| `.artideck/artifacts/document/*` | 上面两份的 Ryugi 原件（含图片 assets，可在页面中作答决策题） |
| `.artideck/artifacts/html/visual-tinker/` | 交互式 A/B 划像调参器（7 帧 × 37 配置，187 张裁切图） |
| [`raw/`](raw/) | `deep-survey` 三组 deep 调研原文（Codex / Grok-X / Google / GitHub / HN） |

## 关键结论（一句话版）
1. 视频留在 mpv 自建的 gpu-next / macvk 窗口里，SwiftUI 做子窗口 HUD。libmpv 的 OpenGL 嵌入会失去 compute shader（ArtCNN / RAVU），ArtCNN 连旧版 vo_gpu 都不支持。
2. M5 基线链（Clamp + Restore M + Upscale M）在 24 fps 播放时 0 延迟帧，保持为默认。
4. 媒体库：每台服务器一个 SQLite + 首页快照先画 + 图片 tag 强缓存 + 待同步进度队列。交互参考 Hills，缓存参考 Tsukimi / Infuse，身份参考 Animeko。
5. 身份中枢 L0：bangumi-data + Anime-Lists / Fribb / anibridge + Bangumi Archive。日语字幕首选 Jimaku API。

## 已知限制
- 跨芯片换算用的是 Geekbench 6 Metal 分数之比，误差估计 ±20%，换机后需要复测。
- 第一轮只有 B 站低码率源；第二轮已补上 BD。
- 没有功耗 / 温度数据，也没有 24 分钟热机测试。
- ArtCNN 只拿到 7 张真实截图（gpu-next 截图在 macvk 上不稳定），C4F32 没有出图。
- 第一轮的「GPU 占用率」指标受动态调频和后台程序影响很大（同一配置测得 62.6% / 75.1%），已被第二轮的满频毫秒取代。

## 下一步
见仓库根目录 `AGENTS.md`。
