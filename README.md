# Aroha (`aroha.win`)

> **Aroha** —— 面向 macOS (Apple Silicon) 的 AI-Native 沉浸式动画与多媒体播放器。
> 兼具 **Infuse / Hills** 般极速纯粹的多 Emby 服浏览体验、**mpv + Anime4K + RIFE + 原生弹幕** 满血且 24 分钟不掉帧的画质链路，以及由 **「唯一番剧身份中枢」** 与 **「AI 画质/算力余量管家」** 驱动的零打扰智能体验。

- **官方网站**：[https://aroha.win](https://aroha.win)
- **GitHub 仓库**：[https://github.com/asashiki/aroha](https://github.com/asashiki/aroha)
- **VPS 路径**：`/workspace/projects/01-aura-player`（同步挂载于 HaloDeck `/workbench/files/files/projects/01-aura-player`）
- **维护者**：asashiki & 哈基米 (Hakimi)

---

## 📚 文档与本地 Agent 接手导航 (Documentation & Handoff)

如果你是在主人 Mac 本机接手调研与开发任务的 AI Agent，请直接按顺序阅读以下文档（无需让主人重复背景）：

1. 🚀 **[本地 Mac Agent 接手指南与「大调查 + Demo」任务书](docs/LOCAL_AGENT_HANDOFF.md)**（**必读第一站**：明确了第一阶段「大调查 + 画质 Shader 视觉百科图鉴」与第二阶段「首版 Demo 原型」的完整任务清单）
2. 🎯 **[产品蓝图与能力边界规范 (v1.0)](docs/VISION_AND_BOUNDARIES.md)**（经 `/grill-me` 敲定的视觉风格、5 大原生核心、5 个官方热插拔模块与反目标）
3. 💻 **[Mac (M5 Air) 播放基线、实测数据与历史踩坑档案](docs/MAC_PLAYBACK_BASELINE.md)**（无风扇 M5 Air 已验证的 Anime4K + RIFE 参数链、4 大历史卡顿根因剖析、`libmpv` 原生 Metal 窗口集成避坑指南）
4. 🎬 **[大河李斯特硬核看番教程 · 核心播放技术与参考索引](docs/REFERENCE_TIGEREST_67.md)**（精选 mpv 画质链路、Shader 滤镜、缩放/去色带/抖动、补帧压力测试样片与开源工具链坐标）

---

## 核心架构概览 (Architecture Overview)

### 1. 五大原生出厂核心 (Core Capabilities)
1. **Hills / Infuse 风格的多 Emby 服与极速本地缓存**：各 Emby 服务器独立浏览 + 全局跨服搜索，本地 SQLite 持久缓存海报与选集列表，0.5 秒即开即看，绝不套服务器网页壳。
2. **「唯一番剧身份中枢 (One-Match Hub)」三级零延迟引擎**：
   - **L0 本地零延迟查表 (< 5ms)**：直读 Emby `TMDB/TVDB/AniDB ID` 对照内置离线映射表秒转 `Bangumi Subject ID`；
   - **L1 确定性分词与特征匹配 (~100ms)**：Anitopy 规则与弹弹play 哈希匹配；
   - **L2 快响应小模型 API 兜底 (~300-600ms)**：仅在跨季偏移或复杂命名冲突时调用一次并整季缓存，一张“番剧身份证”同时统管 Bangumi、弹幕与所有字幕插件（详情页/暂停面板静默展示，一处修正全局生效）。
3. **M5 Air 满血画质内核与 AI 双向余量管家**：`VideoToolbox` + `gpu-next / Metal` + `Anime4K` + `RIFE (Core ML / Metal)`；支持开播识片配档、番剧级专属配方（Per-Anime Recipe）、**播中发热防卡 & 算力余量向上推荐（Headroom & Thermal Advisor）**，以及暂停帧 **A/B 左右划像实时对比图鉴（Visual Tinker）**。
4. **原生 GPU 纹理缓存弹幕（弹弹play）+ Bangumi 后台静默涂格子**。
5. **CLI (`aroha`) 与 MCP 标准控制面**：支持命令行控制原生无边框窗口、`aroha top / doctor` 实时管线诊断与外部 Agent 协同。

### 2. 官方热插拔模块 (Built-in Hot-Swappable Modules)
默认关闭不占 UI、不耗算力，开启后无缝融入原生菜单（不在播放条乱加按钮）：
- `module-subtitle-hunter`：自动检索中文字幕 + 自动抓取 **[kitsunekko.net](https://kitsunekko.net/dirlist.php?dir=subtitles%2Fjapanese%2F)** 日本原声日语字幕并自动对齐合成为双语虚拟轨道注入原生字幕菜单。
- `module-nico-danmaku`：接入 `asashiki/nico-danmaku-api` 获取日本本土弹幕 + 小模型高频日语弹幕快译。
- `module-language-coach`：「刚才那句」5 秒回放与 AI 语法/梗精解 + 无字幕生肉 ASR 自动听写对齐。
- `module-hakimi-companion`：连接哈基米陪伴 Agent，基于当前时间戳无剧透陪看吐槽。
- `module-terminal-inline` / `module-anirss`：GPU 终端内嵌/悬浮吸附视频画面实验 & 外部 `ANI-RSS` 服务联动。
