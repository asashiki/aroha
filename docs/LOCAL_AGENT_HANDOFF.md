# 给本地 Mac Agent 的接手指南与「大调查 + Demo」任务书

> **嗨，本地 Mac Agent 伙伴！**
> 这份仓库（`asashiki/aroha`，域名 <https://aroha.win>）已经由主人（asashiki）与云端 VPS 上的哈基米（Hakimi / AGY）完成了前期的 **产品定名、域名与 Pages 部署、历史资料清洗，以及 `/grill-me` 深度需求对齐**。
> 因为 `Aroha` 是一款重度依赖 **macOS (Apple Silicon M5 Air) 原生 Metal / Core ML / RIFE 渲染链路与真机视觉体验** 的播放器，主人决定将接下来的 **「深度大调查（Deep Survey）」** 与 **「第一版可交互/可播放 Demo 原型」** 交由运行在 Mac 本机上的你来接力执行！

---

## 一、 接手前必读的 3 份核心文档（5 分钟读完即可建立 100% 上下文）

请按以下顺序阅读仓库内的文档，**无需**让主人从头复述背景：

1. **[docs/VISION_AND_BOUNDARIES.md](VISION_AND_BOUNDARIES.md)** —— **最高优先级（已拍板的宪法）**
   - 明确了 `Aroha` 的「深夜独立放映室」视觉气质、**5 大原生出厂核心**、**5 个官方热插拔模块（插件不往播放条乱加按钮）**，以及**明确不做的反目标（Anti-Goals）**。
2. **[docs/MAC_PLAYBACK_BASELINE.md](MAC_PLAYBACK_BASELINE.md)** —— **本机 M5 Air 实测基线与四大踩坑档案**
   - 记录了主人 MacBook Air M5（16GB / 60Hz / 无风扇）上已验证可用的 `Anime4K (M档) + RIFE 4.25-lite + 弹幕` 基线参数、四大历史卡顿根因（网页错误风暴、暂停态 `AVFoundation` 空转、60fps ASS 弹幕重绘、跨层帧复制），以及 **`libmpv` 在 macOS 上保持 `gpu-next / macvk` 渲染链路的窗口集成关键警告**。
3. **[docs/REFERENCE_TIGEREST_67.md](REFERENCE_TIGEREST_67.md)** —— **硬核看番教程技术与 Shader 参考索引**
   - 浓缩了大河李斯特 67 期视频中的 mpv 画质链路、Shader 滤镜、去色带/缩放参数、补帧测试样片及开源项目坐标。

---

## 二、 主人交代给你的第一阶段任务：「大调查 (Deep Survey)」

在动手写复杂业务代码前，主人希望你利用本机环境与联网检索能力，先做一次扎实、有图有真相的**大调查**，产出調査报告（建议存放在 `docs/surveys/` 下）：

### 调研课题 1：优秀 Emby / 动画播放器 UI 与交互基准调研
主人平时 95% 的片源在 Emby 服务器上，喜欢 **Hills**（多 Emby 服独立管理 + 全局统一检索）与 **Infuse**（极速本地海报/元数据缓存、秒开继续观看）的干脆体验，同时认可 **Animeko** 在 Bangumi 追番上的省心。
- **你要调研的开源/标杆项目**：
  - `IINA` (`https://github.com/iina/iina`) —— macOS 原生窗口交互、快捷键、OSD 与插件挂载槽位设计；
  - `Animeko` (`https://github.com/open-ani/animeko`) —— Bangumi 番剧/单集映射、弹幕渲染与追番体验；
  - `Hills` / `Infuse` / `VidHub` / `AfuseKt` / `NipaPlay-Reload` / `Tsukimi` (`https://github.com/tsukinaha/tsukimi`，基于 GTK4/mpv 的高颜值开源 Emby 客户端) 等同类 Emby 播放器的**多服务器切换、本地 SQLite 元数据缓存策略与番剧详情页布局**；
  - `yetone/magpie` (`https://github.com/yetone/magpie`) —— 学习它如何用极简、有品位的设计把 Desktop GUI、CLI 与 AI Agent 统一起来。
- **产出要求**：对比它们的首屏结构、详情页选集动线、本地缓存机制，提炼出最适合 `Aroha` 的 UI 原型方案。

### 调研课题 2：《Aroha 画质与 Shader 视觉百科图鉴》（教主人看懂参数的图文指南）
主人明确提出：**希望有一份带小图对比、能直观读懂每个画质参数“带来什么视觉效果、增加多少 M5 算力损耗”的活体文档**。
- **你要调研并实机截图对比的开源技术**：
  1. **超分与线条修复 Shader**：`Anime4K`（Restore M / L / Soft L、Upscale M / L、Clamp Highlights）、`ArtCNN`（C4F16 / C4F32 等实时向模型）、`FSRCNNX`、`RavU` / `Kraken` 的最新进展与适用场景（老番赛璐璐 vs 新番数码作画）；
  2. **基础画质链路**：缩放算法（`ewa_lanczos` vs `spline36` vs `mitchell`）、去色带（`Deband` 参数对暗部天空/渐变色块的改善）、抗振铃（`antiring`）；
  3. **Mac Apple Silicon 补帧路线**：`Tigerest` 现有的 `VapourSynth + Core ML/Metal RIFE 4.25-lite` 链路 vs 原生 Swift/Metal 方案（如 `cinemore/rife-metal`）在 M5 Air 上的真实耗时与 60Hz 显示节奏表现。
- **产出要求**：在本机用真实动画帧跑出 **开启前 vs 开启后 200% 局部放大对比图**，实测 M5 Air 上的毫秒级 Pass 耗时，写成通俗易懂的图文手册（后续还将直接用作播放器内「Visual Tinker A/B 划像调参器」的内置说明卡片）。

### 调研课题 3：macOS 外壳与播放内核零妥协集成方案验证
- 实测验证如何在新外壳（如 `SwiftUI + AppKit` 或主人认可的轻量混合方案）中集成 `libmpv / gpu-next (Metal) + RIFE + 原生 GPU 字形纹理缓存弹幕`，确保 **100% 不丢失现有 M5 基线画质与帧率**，且彻底消灭暂停态 `AVFoundation` 音频空转问题。
- 调研「唯一番剧身份中枢 (One-Match Hub)」所需的离线跨站 ID 映射表（`anime-lists` / `anibridge-mappings` / `Bangumi-ani-ids`）与 **[kitsunekko.net](https://kitsunekko.net/dirlist.php?dir=subtitles%2Fjapanese%2F)** 日语原声字幕自动抓取对齐方案。

---

## 三、 第二阶段任务：构建第一版 Demo 原型

在大调查获得主人认可后，按照以下优先级为他打造第一版能在 Mac 上亲手把玩的 Demo：

1. **视觉与媒体库交互原型**：
   - 展现「深夜独立放映室（Translucent Obsidian & Warm Amber + Ambient Aura 悬停氛围光）」的审美；
   - 实现 Hills 风格的多 Emby 服连接、SQLite 封面/剧集秒开缓存、一屏铺开的番剧详情页与全局跨服搜索。
2. **满血播放内核 + 纯净 OSD HUD**：
   - 点开即播（画面 100% 纯净，0 弹窗打扰），跑通 `Anime4K + RIFE + 零掉帧弹幕`；
   - 按快捷键呼出半透明毛玻璃 HUD：展示当前生效链路、**M5 算力余量/温度双向建议（Headroom & Thermal Advisor）**、**暂停帧 A/B 左右划像实时对比（Visual Tinker）**，以及静默识别好的**「唯一番剧身份证」**。
3. **CLI (`aroha`) 与 Agent 控制面闭环**：
   - 支持从终端启动播放、读取实时性能快照 (`aroha top / doctor`) 与安全应用/回滚画质配方。

祝你们在 Mac 上开发愉快！需要 VPS 侧或云端哈基米配合任何远端接口、域名或数据服务时，随时联动喵！🐾✨
