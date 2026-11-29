# Aroha 第一阶段大调查报告

2026-11-29 · Mac 本机 Agent（Claude）· 机器：MacBook Air M5 / 16GB / 60Hz / macOS 27.2.1 · mpv 0.42.0 + libplacebo 7.387 + MoltenVK 1.4.2

> [!IMPORTANT]
> **先说结论。**① 视频必须留在 mpv 自己的 `gpu-next / macvk` Metal 窗口里，SwiftUI 外壳做成贴附其上的子窗口 HUD。走 libmpv 的 OpenGL 嵌入会直接失去 ArtCNN / RAVU 这类 compute shader（ArtCNN 连旧版 vo_gpu 渲染器都不支持）。② 现有 M5 基线链路（Clamp + Restore M + Upscale M）在正常播放、RIFE 后 48 帧/秒、以及与 RIFE 同时推理三种情况下，实测都是 0 延迟帧，应保持为默认。**开着 RIFE 时没有余量升到 Restore L / ArtCNN**（L 链与 RIFE 同开会出现 17–31 个延迟帧；ArtCNN 在 48 fps 下即使不开 RIFE 也有 41–44 个），这两档只在不开补帧时提供。RIFE 必须用 `cpu-ane` 策略，并且需要补一层局部切镜检测。第二轮用 BD 源和满频稳健测速建立了跨芯片预算模型：本机 M5 链 + RIFE 预测占用 91%（关后台加风扇约 75%）；4K 片源开 Anime4K 成本约 3 倍、收益为 0，应自动关闭。③ 媒体库采用「每台服务器一个 SQLite + 首页快照先画、后台增量」，交互抄 Hills，缓存抄 Tsukimi / Infuse，番剧身份抄 Animeko。④ 身份中枢 L0 层可以直接用 bangumi-data（含 TMDB / AniDB → Bangumi）加 Fribb / anibridge 映射表。日语字幕优先接 Jimaku API，Kitsunekko 作为补充。

配套的可交互图鉴：[Aroha 画质与 Shader 视觉百科图鉴](ryugi:document/shader-encyclopedia)（左右划像 A/B、200% 局部放大、逐 Pass 毫秒）。

## 0. 本次调查怎么做的

- **联网检索**：用本机 `deep-survey` 跑了 3 组 `deep` 调研（Codex web_search、Grok X 搜索、Google Grounding、GitHub 官方索引、HN），每组 5 路通道全部成功，并做了二阶段仓库真实性核验。原始报告见 `docs/surveys/raw/`。
- **关键事实亲自复核**：mpv PR #18845（Render API 默认 gpu-next）与 #18788（AVFoundation 暂停忙循环修复）的合并状态，以及 `render.h` 的后端列表，都用 `gh` 直接核对过。
- **本机实测**：测试片源为 B 站公开 1080p 片段，包括《葬送的芙莉莲》PV（0.42 Mbps，重压缩 Web 源）、《孤独摇滚》BD OP（1.5 Mbps）、《星际牛仔》1998 OP、《轻音少女》第二季 OP1。shader 取自 Tigerest 自带的全套 GLSL。RIFE 直接加载 Tigerest 的 `tigerest-rife-vs` 插件与 4.25-lite Core ML 模型。

> [!WARNING]
> **第二轮更新（2026-11-30）**：已经用 Emby 上的 BD Remux 完成复测，并改用不受降频和后台干扰的「进程级 GPU 时间 × 频率折算」测速法，搭建了跨 M 系列芯片的预算模型，详见 [M 系列性能模型](ryugi:document/m-series-performance)。仍然没做的：24 分钟真实窗口热机测试（需要全屏播放窗口持续在前台）。

## 1. 课题一：Emby / 动画播放器 UI 与缓存基准

### 1.1 竞品速查表

| 项目 | 平台 / 栈 | Star · 许可 | 最值得学的 | 代码能否借 |
| --- | --- | --- | --- | --- |
| IINA | macOS · Swift + libmpv（OpenGL CAOpenGLLayer） | 47.4k · GPL-3.0 | 原生窗口、OSD、可固定侧栏；JS 插件 API 分 OSD / Overlay / Sidebar 三个挂载槽 | 只学设计（GPL） |
| Animeko | KMP + Compose；桌面播放用 VLC | 22.2k · AGPL-3.0 | Bangumi 条目 + 条目内 `ep` 作为身份；分割放送用 `sort` 与 `ep` 双字段；季名对不上时走 Series → Seasons → Episodes | 只学设计（AGPL） |
| Hills | Android / Windows（无 Mac 版） | 闭源 | 聚合视界、跨服聚合搜索、同片多源、同服多线路与故障转移、播放中切线路 | 不能 |
| Infuse | Apple 全平台 | 闭源 | Library 模式（本地库、可合并多源、离线浏览）与 Direct 模式（按需拉取）两档；继续观看与 Next Up 分开 | 不能 |
| VidHub | Apple 全平台 | 闭源 | 文件源与媒体服务器统一管理；直连免刮削 | 不能 |
| NipaPlay-Reload | Flutter + Rust，含 Apple Silicon | 1.9k · MIT | 弹弹play 匹配、Bangumi 进度同步、本地进度不被旧值覆盖；M5 上改为不透明合成后功耗约 30W → 7W | **可以**（MIT） |
| Tsukimi | Rust + GTK4 + mpv | 3.1k · GPL-3.0 | 四种缓存策略（有缓存就用、强制刷新、绕过、先读后刷）；图片键 `{id}-{type}-{tag}` | 只学思路 |
| Swiftfin | iOS / tvOS · SwiftUI | 4.3k · MPL-2.0 | 以 ServerID 为凭证主键，只存 token 不存密码；首页分组独立加载 | 可按文件摘（MPL） |
| magpie | Go · 菜单栏 + TUI + CLI + Web | 43k · MIT | 同一本地网关同时暴露 GUI、CLI、Agent 接口 | 可以，但只借结构 |

### 1.2 三条动线对比

| 维度 | Infuse | Hills | Animeko | Aroha 取法 |
| --- | --- | --- | --- | --- |
| 首屏 | 继续观看横图顶栏 + Next Up（可钉）+ 最近添加 | 聚合视界：多服务器入口并列 | Bangumi 在看 + 时间表 | 三行：继续观看（本地先出）/ 接下来 / 最近添加；每张卡标来源服务器 |
| 详情页选集 | 季选择器 + 集列表；曾修过从续看进入时丢季选择器的问题 | 下一集预加载；同标题多版本 | 条目内 `ep`，分割放送单独处理 | 主按钮「继续第 N 集」；季切换原地重绑选集；片源版本在集内切换 |
| 缓存 | Library 本地库 vs Direct 按需 | 播放磁盘缓存，进度按服务器同步 | Room 落库 | 每个 ServerID 一个 SQLite + 图片 tag 强缓存 + 待同步进度队列 |
| 多服务器 | Library 合成一个库 | 并列 + 全局搜索 + 多线路 | 多数据源聚合 | 并列独立；全局搜索并发、逐批出结果并标来源；「换线路」和「换服务器」分成两个动作 |

### 1.3 本地缓存方案（推荐）

```mermaid
flowchart LR
  UI[SwiftUI 首页/详情] -->|0 ms 读| DB[(SQLite · 每 ServerID 一库)]
  UI -->|图片| IMG[(图片缓存 · 路径去主机 + image tag)]
  SYNC[后台同步器] -->|Resume / Latest 小列表先刷| EMBY[Emby API]
  SYNC -->|分页校对 · 指数退避 · 错误聚合| EMBY
  SYNC --> DB
  Q[待同步进度队列] -->|恢复联网先推进度| EMBY
  SEARCH[全局搜索] -->|先 FTS5 本地| DB
  SEARCH -->|再限并发查各服| EMBY
```

- **Items 轻量查询**：Emby 列表默认返回精简 DTO。用 `Fields` 只追加需要的字段，用 `EnableImageTypes` / `ImageTypeLimit` 收窄图片，纯索引页关掉 `EnableUserData`。Jellyfin 维护者实测，慢远端上 1,334 部电影的百条分页从约 8.0 秒降到 0.3 秒（仅代表其测试环境）。
- **图片**：带上 DTO 里的 image tag，就能拿到强缓存响应头；tag 变化即表示图片已换。缓存键用「去掉主机和端口的路径 + tag + 尺寸档」，内外网线路可以共享同一份缓存。
- **根除 Tigerest 痛点 A**（6 分钟内 100 万条 `Failed to fetch`）：原生 API 客户端统一做指数退避、同类错误聚合、请求去重。整个客户端没有 WebView。
- **实测踩坑：302 直链型 Emby**：你的服务器直接请求 `/Videos/{id}/stream` 会被 302 到一个「资源失效.mp4」占位视频；必须先 `POST /Items/{id}/PlaybackInfo`（带 `X-Emby-Authorization` 客户端标识），用返回的 `DirectStreamUrl`（含 `PlaySessionId`）再取 302，才会跳到 115 网盘 CDN 上的真实文件。这个直链**绑定发起请求时的 User-Agent**（换 UA 就是 403），Infuse 风格的 UA 还会被服务端直接拒绝。另外经过本机代理时 TLS 握手偶发失败，需要重试。**Aroha 的 Emby 客户端必须原生支持这套流程**：PlaybackInfo → 302 → 同一 UA 交给 mpv（`--user-agent`），失败时带退避重试。
- **验收三条路径**：断网冷启动时，首页能否立刻显示上次观看；从跨服搜索进入分割放送时，能否选中正确的那一集并保留片源；离线看完恢复联网后，进度能否同步且不被旧值覆盖。

## 2. 课题二：画质与 Shader（摘要）

完整内容见 [Shader 视觉百科图鉴](ryugi:document/shader-encyclopedia)，可交互对比见 [Visual Tinker](ryugi:html/visual-tinker)。核心结论：

| 问题 | 实测答案 |
| --- | --- |
| 现行 M5 基线（Clamp + Restore M + Upscale M）还能用吗？ | **能，作为默认。**满频成本 12.6 ms / 帧；BD 源上边缘锐度 +10%–19%，低码率源 +18%。本机预测占用：不开补帧 37%；开 RIFE 91%（边缘，关后台加风扇约 75%）。 |
| 余量够不够升到 Restore L？ | **本机：不开补帧时够（50%），开补帧时不够（118%）。**换机后可升档：Pro 14 M5 87%、M6 70%、M5 Pro 20 核 47%。BD 上 L 并不比 M 更锐，升档的收益有限。 |
| ArtCNN 值不值得引入？ | 画质取向更「干净」，但 C4F16 在 48 fps 下有 44 个延迟帧，C4F32 在 1× 就跑不动。**只作为「不开补帧」时的可选档。**它只能跑在 gpu-next 上。 |
| UL / GAN / 激进链？ | UL 满频约 60 ms，是 M 的 7.7 倍，而 BD 上的锐度和 M 几乎相同；激进链约 110 ms，连 M5 Max 都需要 150%。都不值得。 |
| RIFE 怎么配？ | **保持 **`cpu-ane`**（Tigerest 已是如此）。**和 M5 链同开时，每帧从 56 ms 降到 36 ms（预算 41.7 ms）。实测 ANE 只有 0.2–0.3 W，Encoder / Refine 实际是 CPU 在跑（约 8 W）。另外需要补一层局部切镜检测，并且 ≥4K 片源会被旁路。 |
| 默认配方（建议） | `ewa_lanczos` / `mitchell` · antiring 0.8 · deband 1/24/12/6 · Clamp + Restore M + Upscale M（4K 片源关闭 Anime4K，老片可降为 Restore S）· RIFE 4.25-lite 2×（cpu-ane）· `ao=coreaudio` · 全屏时按面板原生分辨率输出 |

**RIFE + shader 同开：RIFE 每帧耗时**

| case | cpu-gpu | cpu-ane |
| --- | --- | --- |
| RIFE 单独 | 22.7 | 18.6 |
| + M5 基线链 | 56.4 | 36.1 |
| + Restore L 链 | 80.1 | 53.7 |

> [!TIP]
> **关于 Tigerest**：它的主程序在调用插件时传入的就是 `split-coarse-metal` + `cpu-ane`（vpy 里的 `cpu-gpu` 只是不传参时的默认值）。本次实测证明这是对的：同开 shader 时，cpu-gpu 会超出预算。**Aroha 应沿用 cpu-ane，并且绝不能回退到 cpu-gpu。**

## 3. 课题三：macOS 外壳与播放内核集成

### 3.1 三条渲染路线

| 路线 | 能否用 gpu-next | compute shader（ArtCNN / RAVU） | 外壳自由度 | 结论 |
| --- | --- | --- | --- | --- |
| A. libmpv Render API → OpenGL（IINA 现状） | 0.42 发布版不能；11-22 合入 master 后可以 | **不能**：macOS 的 OpenGL 上限是 4.1，没有 compute | 最高，SwiftUI 直接嵌入 NSView | 会丢掉 ArtCNN / RAVU，并且绑死在已弃用的 OpenGL 上 |
| B. mpv 自建窗口 gpu-next + macvk（Tigerest 现状、本次测试路径） | 能 | 能（本机实测 ArtCNN、RAVU 都正常出 Pass） | 中：外壳通过子窗口贴附 | **推荐给 Demo** |
| C. fork：macvk 接受宿主传入的 `CAMetalLayer` | 能 | 能 | 最高 | 长期目标；上游 0.41 / 0.42 的 `wid` 在 macOS 上没有定义 |

**Demo 架构**：Swift 主进程通过 libmpv 客户端 API 启动 `vo=gpu-next`。mpv 自建的无边框 Metal 窗口作为「画面层」，SwiftUI 的毛玻璃 HUD 和媒体库放在 `NSPanel` 中，以 `addChildWindow` 贴附在画面窗口上方，跟随移动和全屏。这样视频管线和 Tigerest 完全一致，外壳也不会抢焦点导致掉帧。

### 3.2 本机实测发现的三个坑

- **窗口被遮挡或位于其他 Space 时，macOS 会直接停止 Metal 呈现**：此时 `vo-passes` 为空，GPU Pass 停止。这对省电是好事，但 HUD 子窗口不能完全盖住画面层；从全屏 App 启动时，播放窗口要开在当前 Space（测试中用 `--fs --native-fs=no` 解决）。
- `screenshot window`** 在 0.42 + gpu-next / macvk 下不可靠**：窗口不可见时必然失败；可见时也会偶发失败（libplacebo 报 PTS 非单调），重 shader 下尤其常见（ArtCNN 约 28 次截图尝试只成功 7 次，C4F32 一次都没成功）。Visual Tinker 的「暂停帧 A/B」不能依赖这个命令：用 `vf=gpu` 离屏渲染（与窗口画面平均像素差仅 0.4/255，但不支持 ArtCNN），或由外壳自己读取 Metal 层。
- `vo-passes`** 需要窗口可见才会更新**，所以 `aroha top / doctor` 只能在实际播放时采样，并且要如实报告「当前不可见，无数据」。

### 3.3 暂停空转（痛点 B）

`ao=avfoundation` 在暂停后切换设备（例如连上 AirPods）时会进入单核忙循环。IINA #6445 已复现，修复 #18788 于 11-14 合入 mpv master，会随 0.43 发布。`ao=coreaudio` 在暂停 7 秒后会停掉 Audio Unit（#13663）。**建议默认用 **`ao=coreaudio`；只有需要空间音频时，才切到已包含 #18788 的 AVFoundation 构建。验收方法：暂停超过 7 秒、暂停中插拔蓝牙，然后观察进程 CPU 和 `coreaudiod`。

### 3.4 弹幕（痛点 C）

- 放弃每帧重建 ASS 的做法。用 CoreText 排版，按 glyph ID 缓存到 Metal 字形图集（参考 SwiftTerm 的 Metal 渲染器、Metal by Example 的 SDF 方案）。每帧只更新可见实例的 X 坐标，一次 instanced draw 画完。
- 弹幕放在独立的 Metal 层，**不经过视频 shader 链**。暂停时停止连续绘制，seek 后重建可见集合。NipaPlay 的教训：字形生成不能放在主线程等待。
- 弹弹play：`POST /api/v2/match`（文件名 + 大小 + 前 16 MiB MD5）匹配，再 `GET /api/v2/comment/{episodeId}?withRelated=true` 取弹幕。需要申请 AppId，桌面端用签名模式。旧的 `related` / `extcomment` 接口已于 2026 年 4 月下线。

## 4. 唯一番剧身份中枢 · 数据源

| 层 | 数据 | 用途 |
| --- | --- | --- |
| L0 直连 | `bangumi-data`（CC BY 4.0）：同一番组内含 Bangumi / TMDB / AniDB / MAL | Emby 自带 TMDB ID → Bangumi，0 网络请求。实例：《芙莉莲》Bangumi 400602 = TMDB tv/209867 = AniDB 17617 |
| L0 一跳 | `Anime-Lists/anime-lists` XML、`Fribb/anime-lists`、`anibridge-mappings`（集级、含偏移） | TVDB → AniDB → Bangumi；处理季号、集偏移和非标准排序 |
| L0 集级 | `bangumi/Archive` 每周导出（subject + episode 的 `sort` / `type`） | 离线拿到真实 `episode_id`，涂格子时不需要联网查询 |
| L1 | `anitopy` / `Aniparse 2.0` 文件名解析 + 弹弹play 哈希匹配 | 非 Emby 来源或 ID 缺失时使用 |
| L2 | 小模型兜底，按整季缓存结果 | 分割放送、OVA、总集篇、绝对集号 |

> [!NOTE]
> manami 的 anime-offline-database 已于 2026-07 归档，不建议依赖。各路径对 Bangumi 的全量命中率目前没有公开数据。建议拿你实际的 Emby 库做分母，统计「直接唯一命中 / 一跳唯一命中 / 多候选 / 缺失」四类。

### 4.1 Bangumi 静默涂格子

- 先用 `GET /v0/episodes?subject_id=…&type=0` 取正篇章节的 `episode_id`。确认条目已收藏后，`PUT /v0/users/-/collections/-/episodes/{id}` 提交 `{"type":2}`，成功返回 204。
- 首次同步前先读取条目收藏，只在条目缺失时才创建，避免把用户已有的「看过」改写成「在看」。只有在条目和单集都唯一确认时才写入；置信度低的放进「待确认」。
- OAuth 不支持 PKCE，且换 token 需要 `client_secret`。公开分发时应由 aroha.win 的服务端代为换取和刷新 token。

### 4.2 日语字幕（module-subtitle-hunter）

- **Jimaku.cc**（Kitsunekko 的后继者）：`GET /api/entries/search?anilist_id=…` 加 `/api/entries/{id}/files?episode=…`，用 API key 鉴权，需要处理 429。身份中枢已经有 AniList ID，可以直接查询。**首选**。
- **Kitsunekko**：日文目录仍可以按 HTML 解析，已有 `Ajatt-Tools/kitsunekko-mirror` 镜像。`robots.txt` 尚未核实，建议只做低频按需抓取，或者直接读镜像。
- **对齐**：剪辑版本相同时用 `ffsubsync`（语音活动检测 + FFT）；TV 版和 BD 版之间存在分段剪辑差异时用 `alass`。

## 5. 进入第二阶段前需要你拍板的事

以下问题可以直接在本页作答，我会据此进入 Demo 阶段：

- Demo 外壳采用 [recommended: mpv 自建 Metal 窗口 + SwiftUI 子窗口 HUD（推荐，画质零损失）]
- Demo 第一个可玩版本优先做 [recommended: 播放内核 + HUD + Visual Tinker（先验证画质链与外壳）]
- RIFE 的接入方式 [recommended: 复用 Tigerest 的 4.25-lite Core ML 插件（已验证可独立加载），默认 cpu-ane]
- 热机测试：[recommended: 我离开电脑时，你跑 24 分钟全屏热机测试（Anime4K + RIFE 实时播放，记录功耗、温度、降频）]

### Demo 阶段的验收口径（建议）

- [x] 同一片源下实测证明 gpu-next / macvk 已激活，Anime4K 链与 RIFE 真正输出约 47.952 fps，`aroha doctor` 如实报告是否旁路
- [x] 呼出 HUD、全屏切换、窗口缩放时，延迟帧为 0
- [x] 暂停 10 秒后进程 CPU 接近 0%（coreaudio）
- [ ] 断网冷启动，首页能立即显示继续观看
- [x] 5000 条弹幕同屏时，CPU 与 GPU 占用不超过无弹幕时 +5%
