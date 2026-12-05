# 第二阶段 M2 · 状态与交接

> 执行方案见 `PHASE2_M2_PLAN.md`。本文件按步骤追加实测、未验证项和坑。

## 第 0 步 · 观感盘点（2026-12-05）

构建：`build/Aroha.app`（与 `main` 上 M1 最后一次代码提交 `8a081ca` 一致）。截图存 `build/look/`（不入库）：

| 文件 | 画面 |
|---|---|
| `01-home.png` | 首页：服务器名 + 「继续观看」16:9 横卡 + 「最近添加」竖海报，纯黑底 |
| `02-detail.png` | 详情：左海报、右标题/简介/琥珀色「播放第 N 话」，下方单集列表（缩略图 + 集名 + 时长） |
| `03-play-hud.png` | 播放 + HUD：半透明灰卡，链路/画质/RIFE/帧率/帧/GPU/Pass/余量 + 1–4 档位 + R 补帧 |
| `04-play.png` | 播放画面（无 HUD） |

### 执行者观察（待主人意见补充/推翻）

- 首页：两排都是横向滚动、没有媒体库入口和搜索；标题行只有服务器名，层级偏平。
- 详情：海报与简介挤在左上，右侧大片空白；单集描述有中英混杂（Emby 元数据原样显示），文件名式集名（`…1080p.WEB-DL…`）没有清洗。
- HUD：信息完整但偏工程向（Pass、预测 U、θ），普通观看时信息过多；「画质」行在 4K 旁路时用警示色，容易被误读为故障。
- 播放窗口被别的窗口完全遮挡时 mpv 停止出帧（`doctor` 显示「窗口当前不可见」，进度不走），与 M1 记录一致。

### 主人意见

- 「Tigerest 仓库里用的技术与实现方式可以学，但审美与设计风格不喜欢。」→ 界面风格继续走自己的「深夜独立放映室」方向，不向 Tigerest 的界面靠拢。
- （待补：看完截图后的具体意见）

### 从 Tigerest 公开仓库学到的技术点（只学技术，不学界面）

> 方案里原写「不再研究 Tigerest」，主人本次明确允许学习其技术实现，因此补记。

1. **系统原生补帧（VideoToolbox 帧处理器，macOS 26+）**：`VTLowLatencyFrameInterpolation`（低功耗，2×/4×，≤1920×1080）与 `VTFrameRateConversion`（画质优先，任意帧率）。不需要模型，跑在 GPU/ANE 上，不走 CPU。其 wiki 记录 M4 Pro、1080p 23.976 动画：画质优先约 22 ms/对（忙时 p95 31–45 ms），低功耗约 12–19 ms。实现是一个自定义 mpv 视频滤镜（`apple/NativeInterpolation/vf_tigerest_vtfi.c` + Obj-C 包装），即需要自编 mpv。
   - 对我们的意义：现行 RIFE 的瓶颈是 Encoder/Refine 跑在 CPU（约 8 W），无风扇机身持续负载降频。VT 帧处理器避开 CPU，是 **C4「自有补帧后端」的首选候选**，优先级高于 rife-metal。
   - 最快落地路径：**B（预处理）先用 VT**——离线用 AVFoundation 解码 → `VTFrameRateConversion` → `hevc_videotoolbox`/AVAssetWriter 编码，全在 Swift 内完成，不需要改 mpv、不依赖 Tigerest 插件。实时路径（C）要么自编 mpv 加 vf，要么等 mpv 上游，留到 C4 评估。
2. 退回策略：按每对源帧实际耗时判断，画质优先持续超预算 → 先降到低功耗档 → 仍不行恢复原帧并提示。与我们 C3 的思路一致，可加一级「降档」再关闭。
3. 切镜与静止画面不补，直接重复原帧（避免鬼影）。
4. 补帧直接吃硬解帧（零拷贝），开补帧时不用 copy-back。

## 第 1–4 步结果（2026-12-05）

| 项 | 结果 |
|---|---|
| 补帧 | 改用苹果系统补帧（`VTLowLatencyFrameInterpolation`），自写 VapourSynth 插件 `app/Plugins/vtinterp`，由 `build-app.sh` 编进 `Contents/PlugIns`。独立测试 1080p 每帧 10.5 ms，60 秒不降频（电池供电）。App 内 M5 链 + 补帧 60 秒：47.95 fps，丢帧 0，延迟帧 4，每帧 14.4 ms |
| Tigerest | 代码已无依赖。shader 由 `scripts/fetch-shaders.sh` 从 Anime4K v4.0.1 / ArtCNN 上游下载到 `~/Library/Application Support/Aroha/shaders` |
| 自动选档 | 默认 `auto`（`SourceClassifier`）：4K/HDR → 底座，1080p 高码率 → ArtCNN，1080p 网络源 → M5，720p → Restore L，SD/4:3 → Restore S；开补帧按 48 fps 预算自动降档。App 内四个分支实测正确，自检 20 项通过 |
| 未测 | ArtCNN、Restore S 的真实 GPU 成本（现为估算）；Emby 片源（重签名后钥匙串弹窗待点「始终允许」）；补帧跟不上时自动退回（未做） |

## 补帧改为跟随屏幕刷新率（2026-12-05）

- 目标帧率 = 当前屏幕刷新率（mpv `display_fps`；60 Hz → 59.94/60，ProMotion → 120），不再固定 2×。整数 2×/4× 用 `VTLowLatencyFrameInterpolation`，其余倍率（24→60 = 2.5×）用 `VTFrameRateConversion`（需 RGhA，插件内用 `VTPixelTransferSession` 硬件转换）。
- 本机（M5 Air，60 Hz）App 内 24→59.94、85 秒：丢帧 0，延迟帧 1，每对原帧 33 ms（p95 36–40，预算 41.7）；自动选档按 60 fps 预算降到 Restore S。
- 自动退回：10 秒内迟到/丢帧 ≥ 8，或耗时超预算且已掉帧，或 thermalState ≥ serious → 关补帧，HUD 显示原因。强制 120 fps（`AROHA_INTERP_FPS=120`）本机每对原帧 78 ms，已验证自动关闭后 0 掉帧。
- 未测：真实 120 Hz 屏、其他芯片。
- ArtCNN / Restore S 实测（离线满频基准，bocchi_op + violet，按与 M5 链的比值换算）：Restore S 7.0 ms（M5 的 0.55×），ArtCNN 13.8 ms（1.10×）；同法换算 Restore L 得 17.4，与表内 17.2 一致。
