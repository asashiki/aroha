# Aroha

面向 macOS（Apple Silicon）的原生动画与影音播放器。基于纯 **Swift 6**、**SwiftUI / AppKit** 与 **libmpv** 构建，支持直连 **Emby**、**Jellyfin** 与 **Plex** 媒体服务器，并采用热插拔模块化架构，按需启用动画画面增强、弹幕、Bangumi 追番等扩展能力。

> 系统要求：macOS 14.0 (Sonoma) 及以上 · Apple Silicon · GNU GPLv3 · 官网：[aroha.win](https://aroha.win)

---

## 下载安装（macOS Apple Silicon）

- **直接下载安装包**：[Aroha-2.0.0-macOS-arm64.dmg](https://github.com/asashiki/aroha/releases/latest/download/Aroha-2.0.0-macOS-arm64.dmg)
- **全部版本与校验值**：[GitHub Releases（Latest）](https://github.com/asashiki/aroha/releases/latest)

下载 `.dmg` 后打开并将 `Aroha.app` 拖入 `Applications` 即可启动。

> 如遇系统提示「已损坏」或「无法验证开发者」（开源项目未经过 Apple 商业公证），可在终端执行以下命令移除隔离属性后重新打开：
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/Aroha.app
> ```

---

## 核心特性

- **纯 Swift 6 原生体验**：采用 SwiftUI + AppKit 原生窗口与分栏交互，无跨端框架或浏览器壳；默认采用极简黑白（Monochrome）界面，支持跟随系统、浅色与深色模式。
- **libmpv 播放内核**：通过私有串行队列异步驱动 `libmpv`（`vo=avfoundation`），硬件解码 H.264 / HEVC / AV1 与 HDR，完整支持 ASS 特效字幕、多音轨/双字幕切换、片头片尾自动跳过、快捷键操作与原画对比。
- **多媒体服务器支持**：统一抽象 Emby、Jellyfin 与 Plex 客户端，支持多服务器账号切换、本地 SQLite 元数据缓存、继续观看进度同步、季集浏览、搜索及本地视频直接播放。
- **Apple Silicon 动画增强引擎**：集成 [aroha-anime-engine](https://github.com/asashiki/aroha-anime-engine)，面向动画片源提供基于 GLSL 着色器（Anime4K / ArtCNN / NVScaler）的清晰度配方，以及基于 VideoToolbox 的实时/离线补帧能力，并支持按番剧自动记忆画面偏好。
- **零开销热插拔模块系统**：所有扩展功能均以模块形态运行——关闭即销毁实例并撤销所有 UI 入口与播放钩子，不占用常驻资源；除内置 Swift 模块外，还支持基于 `JavaScriptCore` 的 `.arohaplugin` 脚本插件，拖入「模块」页即可安装。

---

## 内置模块

所有模块均可在应用侧边栏 **「模块 → 已安装」** 中随时启停与独立配置：

| 模块 | 分类 | 默认启用 | 说明 |
| --- | --- | :---: | --- |
| **Aroha 超分与补帧** | 画面 | 是 | 基于 [aroha-anime-engine](https://github.com/asashiki/aroha-anime-engine) 的 Apple Silicon 动画超分与补帧引擎，支持自动配方、原画对比与单番记忆 |
| **弹幕** | 弹幕 | 是 | 自动匹配剧集加载弹弹play 与自建源弹幕，支持避让字幕、繁转简与手动检索 |
| **Bangumi 追番** | 追番 | 是 | 侧栏追番列表与首页货架、详情页评分与集数进度展示、看完自动同步标记 |
| **离线预补帧** | 画面 | 否 | 提前对选定动画单集进行系统级离线补帧缓存，播放时降低实时功耗与发热 |
| **离线下载** | 工具 | 否 | 将剧集下载至本机离线观看，播放时自动优先读取本地缓存文件 |

---

## 架构概览

项目以标准 Swift Package 组织为六层单向依赖模块（低层模块不导入高层模块），App Target（`App/`）仅负责应用装配与模块注册：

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

内置 Swift 插件与外部 `.arohaplugin` 脚本插件共享同一套声明式扩展机制，可按需向宿主贡献：

- 侧边栏页面（`SidebarPage`）与首页货架（`HomeShelf`）
- 详情页评分徽章（`DetailBadge`）与扩展区块（`DetailSection`）
- 播放器底栏控件（`PlayerControl`）、更多菜单与右键菜单（`PluginMenuItem`）
- 视频浮层（`PlayerOverlay`）、外挂轨道注入、条目右键动作及播放生命周期钩子

最小脚本插件示例见 [`Examples/hello.arohaplugin`](Examples/hello.arohaplugin)。

---

## 模块路线图（发现 / Discover）

以下模块已在应用内 **「模块 → 发现」** 中规划，后续将以可热插拔模块的形式分阶段落地：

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

---

## 本地构建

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

---

## 相关项目

- **[aroha-anime-engine](https://github.com/asashiki/aroha-anime-engine)** — Apple Silicon 动画超分、GLSL 着色器与 VideoToolbox 补帧引擎研究与实现。

## 开源许可

本项目采用 [GNU General Public License v3.0](LICENSE) 开源许可发布。
