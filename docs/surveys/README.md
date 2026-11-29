# 第一阶段大调查 · 交付索引与接手说明

> 2026-11-29 · Mac 本机 Agent（Claude）· MacBook Air M5 / 16GB / 60Hz · mpv 0.42.0 / libplacebo 7.387 / MoltenVK 1.4.2

## 目标
完成 `docs/LOCAL_AGENT_HANDOFF.md` 第二节的三个调研课题，并给出带实测对比图的《画质与 Shader 视觉百科图鉴》，供主人拍板后进入第二阶段 Demo。

## 交付物
| 文件 | 内容 |
|---|---|
| [`phase1-survey.md`](phase1-survey.md) | 主报告：竞品 UI / 缓存、macOS 集成路线、身份中枢数据源、字幕、Bangumi、决策清单 |
| [`m-series-performance.md`](m-series-performance.md) | **第二轮**：满频稳健测速法、每个配置的满频 GPU 成本、RIFE 的 CPU / ANE / GPU 开销、跨芯片预算模型与各 M 系列机器的预测、换机复测流程 |
| [`shader-encyclopedia.md`](shader-encyclopedia.md) | 画质图鉴：缩放器 / 抗振铃 / Anime4K / ArtCNN / RAVU / FSRCNNX / 去色带 / RIFE，附实测数据和对比图 |
| `.artideck/artifacts/document/*` | 上面两份的 Ryugi 原件（含图片 assets，可在页面中作答决策题） |
| `.artideck/artifacts/html/visual-tinker/` | 交互式 A/B 划像调参器（7 帧 × 37 配置，187 张裁切图） |
| [`raw/`](raw/) | `deep-survey` 三组 deep 调研原文（Codex / Grok-X / Google / GitHub / HN） |
| [`phase1-lab/scripts/`](phase1-lab/scripts/) | 可复跑的测试脚本：出图（`render.py` / `batch_render.py` / `capture.py`）、测速（`bench_all.py` / `combined.py`）、RIFE（`rife_bench.py` / `rife_dump.py`）、指标（`metrics.py`）、数据生成（`gen_data.py`） |
| [`phase1-lab/data/`](phase1-lab/data/) | 原始结果：`bench_results.json`（每配置 GPU 占用 / Pass ms / 延迟帧）、`combined.log`（shader + RIFE 同开）、`rife.log`、`metrics.json` |

## 关键结论（一句话版）
1. 视频留在 mpv 自建的 gpu-next / macvk 窗口里，SwiftUI 做子窗口 HUD。libmpv 的 OpenGL 嵌入会失去 compute shader（ArtCNN / RAVU），ArtCNN 连旧版 vo_gpu 都不支持。
2. M5 基线链（Clamp + Restore M + Upscale M）在 48 fps 和 RIFE 同开时都是 0 延迟帧，保持为默认。开 RIFE 时不能升到 Restore L / ArtCNN。
3. RIFE 4.25-lite 必须用 `cpu-ane`：与 M5 链同开时 36 ms/帧（`cpu-gpu` 为 56 ms，预算 41.7 ms）。背景不变的硬切会被漏检，需要补局部切镜检测。
4. 媒体库：每台服务器一个 SQLite + 首页快照先画 + 图片 tag 强缓存 + 待同步进度队列。交互参考 Hills，缓存参考 Tsukimi / Infuse，身份参考 Animeko。
5. 身份中枢 L0：bangumi-data + Anime-Lists / Fribb / anibridge + Bangumi Archive。日语字幕首选 Jimaku API。

## 第二轮（2026-11-30）
- 片源：Emby 上的 BD Remux（孤独摇滚、紫罗兰、秒速五厘米、星际牛仔、芙莉莲 4K、轻音少女 S2），共 9 段，只截取视频流，放在仓库外的 `aroha-lab/footage-bd/`。
- 拉流流程（见 `phase1-lab/scripts/emby/`）：`AuthenticateByName` → `POST /Items/{id}/PlaybackInfo` → `DirectStreamUrl` → 302 到网盘直链（绑定 UA）→ ffmpeg 用同一个 UA 截取。凭据只放在 `/tmp/aroha-secret/`（600 权限），没有进仓库。
- 测速：`off_bench.py` / `robust.py` 读取 mpv 进程的 `accumulatedGPUTime`，结合 `macmon` 的频率折算成满频毫秒，5 次轮转取中位数。`rife_power.py` 用同样的方法测 RIFE。`rt_bench3.py` + `rife_rt.vpy` 是带真实 RIFE 的全屏实时测速（需要窗口在前台）。
- 模型：`chip_model.py`，数据在 `phase1-lab/data/robust.json`、`rife_power.json`、`chip_model.json`。

## 复跑方法
- 依赖：`brew install mpv`（本次装的是 0.42.0，自带 vapoursynth）；本机已装 Tigerest Theater（提供 shader 集、RIFE 插件与模型）；数值分析用 `uv run --with numpy --with pillow`。
- 片源：脚本默认读取 `~/Project/Aroha/aroha-lab/footage/*.mp4`（B 站公开 1080p 片段，**未入库**，涉及版权）。
- RIFE 插件：把 Tigerest 的 `tigerest-rife-vs.dylib` 和 `libtigerest-rife.dylib` 复制到脚本目录，用 `install_name_tool` 把 `@executable_path/../Frameworks/` 改成 `@loader_path/`，再 `codesign -f -s -` 重新签名（不改动原 App）。帧属性要带 `_TigerestLastFrame` / `_TigerestColorKnown` 等，详见 `rife_bench.py`。
- 测速必须让 mpv 窗口**可见且在当前 Space**（`--ontop --fs --native-fs=no`），否则 macOS 停止呈现，`vo-passes` 为空。

## 已知限制
- **24 分钟真实窗口热机测试还没做**：全屏播放窗口必须持续在前台（你在其他 App 的全屏 Space 里时，macOS 不允许窗口上屏）。
- 跨芯片换算用的是 Geekbench 6 Metal 分数之比，误差估计 ±20%，换机后要按 `m-series-performance.md` 第 7 节复测。
- 第一轮只有 B 站低码率源；第二轮已补上 BD。
- 没有功耗 / 温度数据，也没有 24 分钟热机测试。
- ArtCNN 只拿到 7 张真实截图（gpu-next 截图在 macvk 上不稳定），C4F32 没有出图。
- 第一轮的「GPU 占用率」指标受动态调频和后台程序影响很大（同一配置测得 62.6% / 75.1%），已被第二轮的满频毫秒取代。

## 下一步
1. 主人在主报告第 5 节作答（外壳路线、Demo 先做哪块、RIFE 路线、热机测试时间）。
2. 找主人离开电脑的时间段，跑 24 分钟全屏热机测试（`rt_bench3.py`，带 RIFE）。
3. 进入第二阶段 Demo：Headroom Advisor 直接采用 `m-series-performance.md` 第 6 节的预算模型和自动档位规则。
