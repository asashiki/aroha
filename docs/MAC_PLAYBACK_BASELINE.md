# Mac (Apple Silicon M5 Air) 播放基线、实测数据与历史踩坑档案

> **用途**：供本地 Mac Agent 在开展架构选型、性能验证与画质调优实验时直接复用，避免重走冤枉路或误读统计数据。
> **采集基准时间**：2026-11-08 ~ 2026-11-11

---

## 一、 目标主力硬件与典型片源场景

- **主力硬件**：MacBook Air M5 / 16GB 统一内存 / 内置 60Hz 视网膜屏（视频渲染区约 `2940×1653`，相对 1080p 约 `1.53x` 放大） / **无风扇被动散热**。
- **典型观看场景**：常在床上小电脑桌斜放使用；要求**绝对安静、简洁、不占体积**（严禁把“加外置散热风扇”或“一刀切关掉补帧/画质增强”当成优化方案）。
- **核心片源特征**：95% 来自个人 Emby 服务器；主力为 1080p 动画（H.264 / HEVC，`23.976 / 24fps`，单集约 24 分钟，体积 1–2GB）。
- **核心体验诉求**：**Anime4K 线条修复/放大 + RIFE 补帧 + 弹幕** 三者同时开启，不仅前 3 分钟流畅，更要**连续播完 24 分钟整集（及连续追番热机状态下）不出现微卡、掉帧或异常高负载**。

---

## 二、 已验证工作的 Mac 播放基线 (`tigerest-user-m5-anime4k`)

本机基于 `Tigerest Theater v2.9.5.3`（个人 fork：`https://github.com/asashiki/Tigerest-Theater`，内核 `mpv v0.41.0`）已调通并保留的均衡基线：

### 1. Shader 与渲染参数链
- **档位名称**：`tigerest-user-m5-anime4k`（“M5 Air · Anime4K 均衡（1080p）”）
- **硬解与渲染后端**：`videotoolbox-copy`（注：`copy` 代表将硬解帧拷回供后续 CPU/混合滤镜读取，并非软解）+ `gpu-next / macvk`（经 Metal）。
- **GLSL Shader 链**：
  1. `Anime4K_Clamp_Highlights`
  2. `Anime4K_Restore_CNN_M`
  3. `Anime4K_Upscale_CNN_x2_M`
  *(注：不叠加额外的 Thin、Darken 或 RAVU；相比原软件激进档的双 UL + Thin HQ，M 档在 1.53x 放大倍率下性价比最高。)*
- **缩放与色彩管理**：
  - `scale / cscale` = `ewa_lanczos`
  - `dscale` = `mitchell`
  - 开启自动 ICC 色彩管理
  - 轻度去色带（Deband）：`iterations=1`、`threshold=24`、`range=12`、`grain=6`
- **待对比的画质微调候选**（供 Visual Tinker 图鉴与余量升级测试）：
  - 在 M5 算力余量充裕时，测试单独将 `Restore_CNN_M` → `Restore_CNN_L`（`Upscale` 仍保持 `M`）；
  - 或对比 `Restore_CNN_Soft_L`（针对部分老番锯齿/振铃伪影的柔和修复）；
  - 引入 `ArtCNN`（实时向 C 系列 vs 离线向 R 系列）作为横向对比。

### 2. Mac RIFE 补帧链路事实与边界
- **执行路径**：`Core ML / Metal` 混合路径（`split-coarse-metal`），通过 VapourSynth (`interpolate.vpy`) 与 `RifeEngine.mm` 协同。其中 Encoder/Refine 允许 CPU/ANE，运动估计允许 CPU/GPU，warp/resize/packing 使用 Metal。（注：策略允许 ANE 不代表已证实每一层均在 ANE 执行，需实测 profile）。
- **固定模型约束**：当前 Mac RIFE 内置固定为 `4.25-lite` 模型、固定 `2x` 倍率（`23.976fps → 47.952fps`）。
  - ⚠️ **避坑**：不能将 Windows 端的“任意目标 60fps / 切换 lite 模型”套用到该 Mac 路径上当作现成开关；`47.952fps` 在 `60Hz` 屏幕上存在天然的显示节奏（cadence）差异，不能把 cadence 抖动误判为算力不足。若未来探索 `23.976 → 60fps` 任意时间步插值，可调研 `cinemore/rife-metal` 等原生 Metal 方案，但必须经过整集实测。
- **生效范围**：当前主要支持 `≤1080p`、`≤30fps`、逐行 `BT.709 SDR` 恒定帧率（CFR）；遇到 HDR / 4K / VFR 素材可能自动旁路（bypass），UI 与 CLI 必须诚实报告“实际是否生效”，绝不能只要开关打勾就宣称已补帧。

### 3. 实测基准快照与统计解读铁律
- **顺畅时刻样本**：1080p H.264 (8.87Mbps)，`23.976 → 47.952fps`，音画同步差 `4.2ms`，解码丢帧 `0`，输出累计丢帧 `4`，机身不热且观感丝滑。
- ⚠️ **严禁误读 mpv 统计面板**：
  - 截图中的 `~15.44ms` 仅代表 **GPU 渲染 Pass** 的耗时，**不包含** RIFE 推理、解码与 CPU/内存拷贝的整链耗时；
  - 截图中的峰值 `59.38ms` 是不同 Pass 各自历史独立峰值的简单相加，**不代表某一帧实际发生了 59.38ms 的阻塞**。

---

## 三、 已定位的四大潜在卡顿/能耗真凶（Aroha 架构必须根除的浪费）

在 `Tigerest 2.9.5.3` 上观察到的“初看丝滑、长播微卡、暂停发热”现象，目前已梳理出 4 类独立证据链，本地 Agent 在设计 Aroha 时应逐一规避与验证：

| 编号 | 现象与实测证据 | 根因分析与 Aroha 架构对策 |
| :--- | :--- | :--- |
| **A. 网络与日志风暴** | 旧日志在约 6 分钟内刷出 **超过 100 万条 `Failed to fetch`**（来自内置 WebEngine 的 Emby `playbackmanager`）。 | 套用 Emby 网页壳且缺乏指数退避/去重机制，导致后台高频异常唤醒。**Aroha 对策**：彻底抛弃服务器网页壳，自建原生/轻量 Emby API 客户端，带严格请求退避、错误聚合与本地 SQLite 缓存。 |
| **B. 暂停态音频空转** | 一次暂停状态下，播放器仍占满 **单个 CPU 核心接近 100%**；2 秒采样显示集中在 `AVFoundation` 音频回调与内存分配/释放，而 Lua 与 VapourSynth 均在休眠。 | 高度怀疑 `ao=avfoundation` 在暂停态存在忙循环（busy-loop）。**Aroha 对策**：在 Mac 上对比测试 `ao=coreaudio` 与暂停态音频设备挂起策略，确保暂停即 0% CPU。 |
| **C. 弹幕高频重绘开销** | 单集载入约 5217 条弹幕（阴影 0、描边 1、区域 20%）；`uosc_danmaku` (`render.lua`) 约 **60 次/秒重建两层 ASS 字幕 overlay**。 | 每帧通过 Lua 拼接字符串并触发 libass 重新栅格化合成，造成显著 CPU 与纹理上传开销。**Aroha 对策**：采用原生 GPU 字形/弹幕纹理缓存（每个弹幕词条只渲染一次纹理，后续仅在 GPU 更新 X 坐标），或限制无效重绘、合并重复弹幕。 |
| **D. 帧复制与跨层同步** | `videotoolbox-copy` → VapourSynth (`interpolate.vpy`) → Core ML / Metal (`RifeEngine.mm`) → `gpu-next` 存在多次 YUV/RGB 转换与缓冲区同步。 | 已有相邻帧特征缓存与共享 Metal 缓冲，但仍需分段打点（如使用 Apple `OSSignposter`）测量格式转换、拷贝与队列等待的真实耗时。 |

---

## 四、 关键架构大坑预警：`libmpv` 嵌入 vs. 原生窗口渲染

本地 Agent 在做 GUI 框架与播放内核集成调研时，**必须第一时间验证以下底层事实**：

1. **`mpv v0.41.0` 的 `render.h` 公开嵌入 API 仅列出 OpenGL 与 Software 后端**，并非现成的原生 Metal View 接口。
2. `Tigerest 2.9.5.3` 在 macOS 上之所以能跑通 `gpu-next / macvk (Metal)` + `RIFE`，是因为它使用了 **libmpv 原生创建的 `NSWindow`（见 `src/player/MpvVideoItemMac.mm`）并在其上做窗口识别与输入事件协调**，而不是简单把 `libmpv` 塞进一个普通的跨平台 WebView 或 OpenGL 子控件。
3. **验证铁律**：任何候选 GUI 外壳（无论是 `SwiftUI + AppKit`、`Wails / Tauri + 原生 Metal 视窗协调`，还是其他方案），**不能只以“能放出一个 MP4 画面”宣布成功**。必须在同一片源下实测证明：
   - `gpu-next / macvk` 真正激活；
   - `Anime4K` shader 链与 `RIFE 4.25-lite` 真正输出 `~47.952fps`；
   - 自动 ICC 色彩管理未丢失；
   - 窗口缩放、全屏切换、呼出半透明 HUD 时无掉帧与焦点抢夺。

---

## 五、 既有源码参考坐标（按需查阅）

- **个人 Fork 仓库**：`https://github.com/asashiki/Tigerest-Theater`（基线 tag：`v2.9.5.3`）
  - Mac RIFE 架构说明：`dev/macos/rife/README.md`
  - RIFE Core ML / Metal 引擎实现：`src/player/interpolation/RifeEngine.mm`
  - VapourSynth 帧桥接与色彩转换：`resources/mpv/rife/interpolate.vpy`
  - Mac 原生窗口衔接与输入协调：`src/player/MpvVideoItemMac.mm`
  - 弹幕 Lua 渲染脚本：`resources/mpv/plugins/uosc_danmaku/modules/render.lua`
  - 构建与平台依赖配置：`src/CMakeLists.txt`
- **主人自研 Nico 弹幕匹配项目**：`https://github.com/asashiki/nico-danmaku-api`（含 AI 标题归一化、集数对齐与播放器兼容弹幕输出经验）
