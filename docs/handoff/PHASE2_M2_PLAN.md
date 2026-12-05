# 第二阶段 M2 执行方案：画质优先 · 补帧预处理 · 实时补帧自适应

> 2026-12-05 定稿，供下一个执行会话直接照做。前置阅读：`PHASE2_M1_STATUS.md`（M1 实测与坑）。
> 原 M2（多服务器 + FTS5、Visual Tinker）顺延为 M3，原 M3/M4 依次顺延。

## 0. 定位与原则

- **Aroha 是给所有 Apple Silicon Mac 用的工具**，不是只给本机适配。三条处理路线都要做，由设备能力和片源自动决定用哪条：
  - **A. 实时画质增强**：所有设备默认开启，按片源自动选档。
  - **B. 补帧预处理**：离线生成 48 fps 版本，播放时再叠加实时画质增强。任何设备都能用，弱机靠它同时拿到补帧和画质。
  - **C. 实时补帧**：设备能持续跑得动才默认开启；跑不动时自动退回，并提示改用预处理。
- **本机（M5 无风扇 Air）测不了的路径也要做完**：判断逻辑用录制的设备档案和环境变量模拟来测；真实性能留给有风扇机型的用户跑 `aroha bench interp` 回报。
- **不再研究 Tigerest。** 它的 RIFE 插件、模型和 shader 只是暂时借用的本机依赖，不参考它的界面、功能和设计，也不再调查它的私有接口。C 的长期目标是换成我们自己的补帧后端（见 C4），把这个依赖去掉。
- **要尽快能看、能用。** 每个 PR 都要带一个主人能亲手打开看到的变化；性能排查一律限时，超时就记录结论，先往前走。
- 不变的约束：凭据只进钥匙串；外部资产（shader、模型、片源）只从本机路径引用，不入库；重任务用 `nice`，不并发；性能测试前先 `pmset -g batt`，必须插电；锁屏时不开播；走分支 + PR，不直推 main。

## 1. 已知事实（决定方案的证据）

| 事实 | 来源 |
|---|---|
| 只开画质增强（M5 链）持续播放 0 掉帧；Restore L 不开补帧约占预算 50%；ArtCNN C4F16 在 24 fps 可用，48 fps 有 41–44 延迟帧 | M1 实测、第一阶段 |
| 开 RIFE 时，无论 M5 链还是底座配方都掉帧（20 秒 51–81 帧），GPU 只用 33–55% | M1 插电复测 |
| 第一阶段「RIFE 18–20 ms、0 掉帧」是 **5–7 秒短测、63–67 °C**；持续播放 15–25 秒就到 96 °C，RIFE 涨到约 40 ms | `phase1-lab/data/rife.log`、`rife_power.json`、M1 |
| RIFE 的 Encoder/Refine 实际在 CPU 上跑（约 8 W），ANE 只有 0.2–0.3 W | 第一阶段 `rife_power.json` |
| **假设**：实时补帧慢主要是无风扇机身持续负载下的降频，不是 mpv 接入开销（独立 mpv CLI 35 ms，与 App 的 40 ms 相近）。待 C0 证实 | 推断 |
| Tigerest 的 Core ML 模型是 **4.25-lite，固定 1920×1080 输入，grid_scale 0.5** | 模型 `manifest.json`、插件导出字符串 |
| 上游推荐完整 4.25；4.25-lite 伪影多、速度和完整版差不多；SVP 估计基础款 M4 约 720p 48 fps | `docs/surveys/raw/shader-rife.md` |
| 本机已有：`ffmpeg`（含 `hevc_videotoolbox`）、`vspipe`、Tigerest 自带 ArtCNN（C4F16/C4F32 及 DS/DN）、FSRCNNX shader | 本机核查 |

## 2. 执行顺序（快路径）

| 步 | 内容 | 本机可验证 | 预计 |
|---|---|---|---|
| 0 | 主人亲手打开 App 看样子：`open build/Aroha.app`（先 `scripts/build-app.sh`），把首页、详情、播放、HUD 截图，记录主人对观感的意见，作为后续界面调整的输入 | 是 | 0.5 h |
| C0 | 60 秒持续 RIFE 测试（限时 30 分钟），确认降频假设 | 是 | 0.5 h |
| A | 画质优先 + 按片源自动选档 + 余量管家新规则 | 是 | 1 个 PR |
| C1–C2 | 补帧后端抽象、设备能力测试、运行时自动退回 | 判断逻辑可测，性能部分只能本机看「不通过」 | 1 个 PR |
| B | 补帧预处理队列（本地缓存），播放时自动选用 | 是（最适合本机） | 1–2 个 PR |
| C3 / D | rife-metal 等后端调研、主人 GitHub 收藏工具对照表 | 部分 | 时间盒 |

A 完成后，原 M2 的产品功能（多服务器 + 跨服搜索、Visual Tinker 暂停帧 A/B）与 B、C 交替推进，不要让性能工作连续占满。A 和 B 改动的文件基本不重叠，可以开两个 worktree 并行；C1 依赖 A 的余量管家改动，排在 A 之后。

---

## C0. 降频假设验证（先做，半小时）

1. 插电、后台安静、冷机（GPU < 60 °C）。
2. 用 `vspipe` 跑现有 `aroha_rife.vpy` 的离线版本（同一 1080p 片源，循环到约 60 秒输出），每 5 秒记录：RIFE ms 均值/p95、`macmon` 的 CPU/GPU 频率、功耗、温度、`ProcessInfo.thermalState`。
3. 同样条件下在 App 内播放 60 秒（M5 + RIFE），记录同样的数据。
4. 判断：
   - 离线也从约 20 ms 涨到约 40 ms → 坐实降频，M1 文档里「差在接入方式」的说法改正。
   - 离线一直稳定在约 27 ms → 确实有接入开销，按 `PHASE2_M1_STATUS.md` 的排查顺序（分阶段计时、concurrent-frames、软解、免 RGB 转换）再查。
5. 结果写入 `PHASE2_M1_STATUS.md` 的结论段，数据存 `build/`（不入库），摘要入文档。

## A. 画质优先 + 按片源自动选档

### A1 片源分类 `SourceClassifier`（ArohaKit，纯函数，可单测）

输入：宽高、帧率、编码、码率（mpv `video-bitrate`，或 Emby `MediaStreams.BitRate`；都没有时用文件大小 ÷ 时长）、HDR（`video-params/gamma`）、是否交错。

| 片源类别 | 判定（阈值放进 JSON 表，可调） | 默认配方 |
|---|---|---|
| 4K / HDR | 宽 ≥ 3200 或 HDR | `base`（关 Anime4K，现有逻辑） |
| 1080p 高码率（BD 类） | ≥ 1800p 以下且 ≥ 1000p；H.264 ≥ 8 Mbps 或 HEVC/AV1 ≥ 5 Mbps | `artcnn-c4f16`（干净放大） |
| 1080p 低码率（网络源） | 同上分辨率，码率低于阈值 | `m5`（现默认）；预算允许升 `restore-l` |
| 720p 及以下 | 高 ≤ 800 | `restore-l`（放大倍数大，修复收益高） |
| 老片 / SD 4:3 | 高 ≤ 576 或宽高比 ≈ 4:3 | `restore-s`（新增，偏柔，避免过锐） |

- 新增配方：`artcnn-c4f16`（`ArtCNN_C4F16.glsl`，路径同 Anime4K，从 Tigerest profile 读）、`restore-s`。成本先按第一阶段数据填，A3 实测后修正。
- **预算闸门**：在类别默认配方基础上，按实际输出帧率（开补帧时 48，预处理版也是 48）用 `BudgetModel` 往下挑第一个预测占用 ≤ 70% 的配方。所以同一部 BD 片，24 fps 播放可用 ArtCNN，48 fps 版本自动降到 M。
- 用户覆盖：HUD 或 CLI 手动选档后，按**系列**记进该服务器的 SQLite（`kv` 表，键 `recipe:<seriesId>`），下次同系列自动沿用；本地文件按所在目录记。

### A2 默认策略与余量管家新规则

- `recipe` 默认值从 `m5` 改成 `auto`；`aroha recipe set auto|<id>`。
- 实时补帧默认值改为「按设备能力」（C2 产出）；本机测试结果为不稳定 → 默认关。
- `HeadroomAdvisor` 新规则（替换「降画质保补帧」）：
  - 开着实时补帧、出现延迟或丢帧，且 RIFE ms p95 > 0.85 × 源帧间隔 → 判定为**补帧吞吐不足**，建议「关闭实时补帧 / 改用预处理版本」，**不降画质**。
  - 只有 GPU 满频占用 > 92%，且关补帧后仍超预算，才建议降画质档。
- `aroha doctor` 和 HUD 显示：「画质：自动 · 1080p 低码率网络源 → M5」「补帧：关（本机实时不稳定）/ 实时 / 预处理版」。

### A3 验收（本机）

- `aroha-selftest` 加分类器和预算闸门的表驱动用例（每类 2–3 个样例，包括边界码率）。
- 四类真实片源各放 20 秒（4K Remux、BD 1080p、B 站 1080p、720p/老片），`doctor` 显示的类别和配方正确，持续 0 延迟帧。
- ArtCNN C4F16、restore-s 在本机实测满频成本，写回 `Recipe.swift` 的 cost。

## C. 实时补帧：后端抽象 + 设备能力 + 自动退回

### C1 后端抽象 `InterpolationBackend`（PlayerCore）

```
protocol InterpolationBackend {
  id: String                        // "tigerest-coreml" …
  availability() -> String?         // nil = 可用，否则原因（现 Rife.prepare 的逻辑）
  supports(source) -> Bool          // 分辨率、帧率、HDR 限制（现旁路规则）
  filterString(config) -> String    // mpv vf
  config: policy / threads / concurrentFrames / factor
}
```

- 现有 `Rife.swift` 改成第一个实现 `tigerest-coreml`。可调项开放：`compute_policy`（cpu-ane / cpu-gpu）、`core.num_threads`、`concurrent-frames`、hwdec copy 与软解。
- 预留第二个实现的位置，但 M2 不强求：`vs-mlrt`（Core ML 后端，可用完整 4.25 的 ONNX），装了就探测出来。
- 非 2× 倍率（60/120 fps）留给自有后端，M2 不做。

### C2 设备能力测试 `aroha bench interp`

- 用 `vspipe`（不进播放器、不占屏幕）跑 **60 秒持续**负载：本机路径给定的 1080p 片源（没有就用 `BlankClip` + 噪声，标注为合成负载），对每个可用后端和配置记录每 5 秒的 ms p50/p95、温度、`thermalState`。
- 判定：**第 45–60 秒**的 p95 ≤ 0.8 × 源帧间隔（24 fps 源为 33 ms）→ 该分辨率「实时可用」；否则「不稳定」。720p 和 1080p 分别判定。
- 结果存 `Application Support/Aroha/device-profile.json`，键为 `hw.model` + 系统版本 + 插件/模型哈希；任一变化就失效，需要重测。首次开补帧时如果没有档案，提示先测（约 2 分钟，要求插电）。
- 模拟：`AROHA_DEVICE_PROFILE=<文件>` 覆盖档案，用于在本机测「强设备」分支；`aroha-selftest` 用录制的档案测判定逻辑。
- 匿名导出：`aroha bench interp --export` 生成不含路径、用户名的 JSON，方便以后收集不同机型的数据。

### C3 运行时自动退回

- 播放中开着实时补帧时，每秒看：RIFE ms p95（滑动 10 秒）、延迟+丢帧增量、`thermalState`。
- 连续 10 秒超预算，或 `thermalState ≥ serious` → 自动关闭实时补帧（移除 vf，只卡一下），HUD 提示「实时补帧跟不上，已关闭。可预处理本集」并给按钮（接 B）。
- 回差：本次播放内不自动重开；用户可手动再开。
- 本机正好可以测这条：开补帧 20–30 秒内应自动退回，退回后 0 延迟帧。

### C4 自有补帧后端调研（时间盒，与 D 合并；目标是替换借用的 Tigerest 插件）

- `cinemore/rife-metal`：原生 Metal、完整 4.25、半分辨率/四分之一分辨率光流档。评估能否包成 VapourSynth 插件，或在 Swift 侧直接处理解码帧。只写结论和接入成本，不在 M2 实现。
- D：读取主人 GitHub 收藏（`gh api user/starred`，只读）里与补帧、超分相关的仓库，按「画质、速度、Mac 支持、维护状态、能否实时/离线」列对照表，写进 `docs/surveys/`。

## B. 补帧预处理

### B1 处理流水线（独立进程 `aroha-render`，放 `Contents/Helpers`）

```
源（本地文件 / Emby 直链 + 同 UA）
  → vspipe（RIFE 2×，离线配置：优先完整 4.25，没有就 4.25-lite；切镜检测开启）
  → ffmpeg hevc_videotoolbox 编码（10-bit，码率约为源的 1.5 倍，下限 6 Mbps）
  → 与原音轨、内封字幕、章节一起封装成 mkv（-map 0 -map -0:v）
```

- 进程优先级：`nice` + `taskpolicy -b`（后台 QoS），不与播放抢资源。
- **分段可续跑**：按约 2 分钟一段（在关键帧处切）处理，每段完成就落盘，最后用 concat 合并；中断后从下一段继续。
- Emby 源：先用 PlaybackInfo → 302 拿到直链，由 ffmpeg 带同一 UA 读流；网络断了，按段重试。
- 限制：非 CFR、HDR、> 1080p 的片源跳过并写明原因（与实时路径同一套 `supports`）。

### B2 队列与调度（App 内 `PrerenderQueue` + SQLite）

- 任务表：`id, server, itemId, mediaSourceId, sourceFingerprint, state(queued/running/paused/done/failed), progress, segmentsDone, outputPath, error, created`。
- 只在以下条件都满足时运行：插电、没有在播放、`thermalState ≤ fair`、屏幕未锁（锁屏也可以跑，但先只在未锁屏时跑，降低风险）。条件不满足就暂停，恢复后继续。
- 一次只跑一个任务。
- 触发方式：
  - 详情页「预处理本集 / 本季」，CLI `aroha prerender add <文件 | --emby <itemId>>`。
  - 可选的自动模式：看完一集后，把「下一集」排进队列（默认关）。
- 缓存：`Application Support/Aroha/prerender/<serverId>/<itemId>-<mediaSourceId>-rife2x.mkv` 和同名 `.json`（源指纹、模型、参数、耗时）。默认上限 50 GB，按最近播放 LRU 清理，可在 CLI 调整。
- 源指纹：本地文件用大小 + 修改时间；Emby 用 `MediaSource.Id` + `DateModified` + `Size`。不一致就作废重做。

### B3 播放时选用

- 打开条目时，如果有指纹匹配的预处理版本 → 播放本地 48 fps 文件，强制关闭实时补帧，画质档按 48 fps 预算自动选（A1 闸门）；进度仍按原 Emby itemId 上报。
- HUD / `doctor` 显示「补帧：预处理版（RIFE 4.25，2×）」。
- 外挂字幕照常从 Emby 加载（时间轴不变）。
- 详情页每集显示状态：无 / 排队 / 处理中 x% / 已就绪。

### B4 回写 Emby（可选，后做）

- 用户配置了媒体库的本地或 SMB 挂载路径映射时，可选择把成品写到源文件旁边：`<原名> - [48fps RIFE].mkv`，让 Emby 把它识别为同一集的另一个版本，其他设备也能播。默认关，需要用户明确开启。
- M2 只做到 B3；B4 写设计，不实现。

### B5 验收（本机）

- 一集约 24 分钟 1080p 番剧：记录总耗时、每段耗时、温度；中途拔电源 → 自动暂停，插回 → 续跑；成品 47.952 fps，音画同步（在开头、中段、结尾各抽查一处），字幕和章节都保留。
- 预处理版 + 自动画质档持续播放 0 延迟帧（若 ArtCNN 在 48 fps 超预算，闸门应自动降到 M）。
- 源文件改动后指纹作废，重新排队。

---

## 3. 交付与交接

- 分支：`feat/m2-quality-auto`（A）、`feat/m2-interp-adaptive`（C1–C3）、`feat/m2-prerender`（B）；C0、C4、D 的结论随相应 PR 写进文档。
- 每个 PR 更新 `docs/handoff/`：新建 `PHASE2_M2_STATUS.md`，记录实测数据、未验证项、坑。
- 「本机测不了」的项在状态文档里单列：强设备上实时补帧的默认开启、60/120 fps、vs-mlrt 后端。

## 4. 风险与未决

- C0 若证明不是降频而是接入开销，C 的优先级上升，先按 M1 文档的排查顺序修。
- 完整 4.25 没有现成的 Mac Core ML 模型（Tigerest 只带 lite）。B 先用 lite；换完整 4.25 需要 vs-mlrt 或自行转换，放进 C4 调研。
- 预处理成品体积：1080p 48 fps HEVC 约每集 0.8–1.5 GB，50 GB 缓存约 40–60 集，需要提示用户。
- 预处理耗时目前只是估算（热机下约每集 15–25 分钟），以 B5 实测为准。
