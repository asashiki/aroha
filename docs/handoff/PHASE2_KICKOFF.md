# 第二阶段启动：首版 Demo（交接与新会话 Prompt）

> 写于 2026-11-30，第一阶段大调查完成后（PR asashiki/aroha#1 已合并）。
> 用法：开一个新的 Agent 会话（工作目录 `~/Project/Aroha/aroha`），把下面「Prompt」一节整段粘进去。

## 当前状态
- 第一阶段研究资料全部在 `docs/surveys/`，入口是 `docs/surveys/README.md`。三份核心文档：`phase1-survey.md`（主报告）、`shader-encyclopedia.md`（画质图鉴）、`m-series-performance.md`（性能模型）。
- 主人在 Ryugi 主报告第 5 节的 4 道决策题还没提交。本文按调查结论采用推荐选项：**mpv 自建 Metal 窗口 + SwiftUI 子窗口 HUD**、**复用 Tigerest 的 RIFE 插件（cpu-ane）**。Demo 的范围按「两边各做最薄的一层，打通 首页 → 详情 → 播放」来定，播放内核优先保证质量。主人如果改选，以主人为准。
- 24 分钟热机测试推迟：等 Demo 做出来后，用 Demo 自带的 `aroha doctor` 来测。
- 本机环境：MacBook Air 13″ M5（8 核 GPU / 16GB / 无风扇），macOS 27.2.1，Swift 6.4，**只有 Command Line Tools（没有完整 Xcode）**，brew 装有 `mpv 0.42`（含 `libmpv.dylib` 与头文件）、`vapoursynth R82`、`macmon`、`ffmpeg`。机器上通常同时跑着多个 Agent，内存压力大。

---

## Prompt

```text
你在 ~/Project/Aroha/aroha 接手 Aroha（aroha.win）——面向 Apple Silicon 的原生动画播放器——的第二阶段：做出第一版能亲手把玩的 Demo。

【先读，按顺序，不要让主人重讲背景】
1. AGENTS.md → docs/VISION_AND_BOUNDARIES.md（产品宪法：深夜独立放映室、5 大核心、反目标）
2. docs/handoff/PHASE2_KICKOFF.md（本文件：状态与约束）
3. docs/surveys/README.md，然后精读：
   - docs/surveys/phase1-survey.md 第 1.3、3、4 节（缓存方案、外壳路线、302 直链型 Emby、身份中枢）
   - docs/surveys/m-series-performance.md（满频成本、预算模型、自动档位规则）
   - docs/surveys/shader-encyclopedia.md 第 0 节与「先读这几条」
4. docs/MAC_PLAYBACK_BASELINE.md 第四节（libmpv 与 gpu-next / macvk 的窗口集成大坑）
5. 可复用的实验代码：docs/surveys/phase1-lab/scripts/（mpvctl.py 是 mpv IPC 用法，gputime.py 是进程级 GPU 时间，rife_rt.vpy 是在 mpv 里实时跑 RIFE，emby/ 是 Emby 的 PlaybackInfo → 302 → UA 绑定直链流程）

【已定的技术路线（来自第一阶段实测，除非主人改口，不要推翻）】
- 视频由 libmpv 以 vo=gpu-next + gpu-context=macvk 渲染进 **mpv 自己创建的 Metal 窗口**（参考 Tigerest 的 src/player/MpvVideoItemMac.mm：https://github.com/asashiki/Tigerest-Theater）。不要走 libmpv 的 OpenGL Render API 嵌入：macOS OpenGL 4.1 没有 compute shader，会丢掉 ArtCNN / RAVU，而 ArtCNN 连旧版 vo_gpu 都不支持。
- SwiftUI 外壳：媒体库窗口 + 贴附在视频窗口之上的 NSPanel 毛玻璃 HUD（addChildWindow，跟随移动和全屏）。注意：被完全遮挡时 macOS 会停止 Metal 呈现，HUD 不能整块盖住视频。
- 默认画质配方：scale=ewa_lanczos，dscale=mitchell，antiring 0.8，deband 1/24/12/6，glsl 链 Anime4K Clamp_Highlights → Restore_CNN_M → Upscale_CNN_x2_M（shader 文件从本机 Tigerest profile 的 mpv/shaders 读取，不要把它们复制进仓库）。片源 ≥ 4K 时自动关闭 Anime4K。
- RIFE：复用 Tigerest 的 tigerest-rife-vs.dylib + 4.25-lite Core ML 模型，通过 vf=vapoursynth 加载，compute_policy=cpu-ane，pipeline=split-coarse-metal（具体的帧属性怪癖和 dylib / 软链接处理见 rife_rt.vpy 与 m-series-performance.md 第 4 节）。≥ 4K 或非 CFR 时旁路，并在 HUD 和 CLI 里如实显示「实际是否生效」。
- ao=coreaudio（避开 AVFoundation 暂停后忙循环）。
- Emby：原生 API 客户端，不套网页壳。播放必须走 POST /Items/{id}/PlaybackInfo → DirectStreamUrl → 302 → 用同一个 User-Agent 交给 mpv（--user-agent）；带指数退避与错误聚合。凭据存 macOS 钥匙串，绝不写进仓库、日志或输出。主人的测试服务器与账号由主人在 App 里登录时输入（如果你需要用命令行测试，问主人要，或者读主人本机已存在的临时文件，不要在输出里显示 token）。
- 性能遥测：进程级 GPU 时间（ioreg AGXDeviceUserClient → accumulatedGPUTime）+ macmon（频率 / 功耗 / 温度）+ mpv 属性（vo-passes、frame-drop-count、vo-delayed-frame-count、estimated-vf-fps）。Headroom Advisor 采用 m-series-performance.md 第 5–6 节的预算模型（U ≤ 70% 宽裕，70–90% 偏紧，> 90% 回退），回退顺序：降画质档、保补帧。

【本会话要交付的里程碑 M1：可播放的原生壳（按优先级）】
1. 工程骨架：Swift Package（没有完整 Xcode，用 SwiftPM 构建，写一个脚本打包成 Aroha.app 并做 ad-hoc 签名），链接 /opt/homebrew/lib/libmpv。目录建议 app/（App + PlayerCore + EmbyKit + Telemetry 等模块）与 cli/。
2. PlayerCore：用 libmpv 创建 gpu-next / macvk 窗口播放本地文件和 Emby 直链；应用默认配方；可选开启 RIFE；暴露状态（实际生效的链路、输出帧率、丢帧 / 延迟帧、逐 Pass ms）。
3. HUD（快捷键呼出，0.3 秒淡出，等宽数字）：当前链路、RIFE 是否真正生效与合成率、帧率 / 丢帧、GPU 占用与温度、Headroom 建议；可以在几个预设档位之间切换。
4. Emby 最薄一层：登录一台服务器（钥匙串）→ 首页「继续观看 / 最近添加」（SQLite 本地快照先画，后台刷新）→ 番剧详情选集 → 播放（PlaybackInfo 流程）。
5. CLI `aroha`：`aroha play <path|emby-item-id>`、`aroha doctor`（读取正在播放实例的 JSON 性能快照，如实报告旁路原因）、`aroha recipe set <name>`。通过本地 Unix socket / JSON IPC 与 App 通信。
6. 视觉：先用 Ryugi（ryugi:artifacts，配合 ryugi:interface-craft）出一版 artboard，含首页、详情、播放 HUD，风格是 Translucent Obsidian & Warm Amber、Ambient Aura 悬停氛围光，给主人确认。这一步不阻塞内核开发，两边可以并行。

【验收（必须实测，不能以「能放出画面」宣布成功）】
- 同一 BD 片源：gpu-next / macvk 已激活；Anime4K 链真实出 Pass；开 RIFE 时输出约 47.95 fps，合成率约 49%；aroha doctor 的数字与 HUD 一致。
- 呼出 HUD、全屏切换、窗口缩放时延迟帧为 0。
- 暂停 10 秒后进程 CPU 接近 0%。
- 断网冷启动时首页能立刻显示上次的继续观看。
- 弹幕、Bangumi、字幕模块不在 M1 范围内，只预留接口。

【工作约束】
- 主人用简体中文，先说结论，说明简洁。长任务简短报告实质进展；完成后说明结果、验证方式和剩余限制。
- 机器上有其他 Agent 在跑：重命令（全量构建、长时间测速）用 nice，不要并发多个；需要全屏前台窗口的测试，先确认主人不在用电脑。
- 在新分支上工作（例如 feat/demo-m1），按功能小步提交，开 PR；不要直接推 main。
- 外部资产（shader、RIFE 模型、片源）只从本机路径引用，不要入库；动画截图如需入库，只放小尺寸裁切图。
- 结束时更新 docs/handoff/，写清当前目标、已完成结果、修改的文件、验证证据和下一步，方便下一个会话接手。
```

---

## 后续里程碑（供参考，M1 之后再定）
- **M2**：多服务器与跨服搜索（FTS5）、Ambient Aura 媒体库视觉、Visual Tinker 嵌入暂停帧（暂停帧离屏渲染 A/B，用 `vf=gpu` 或外壳自己截取 Metal 层；不要依赖 gpu-next 的 `screenshot window`）。
- **M3**：唯一番剧身份中枢 L0（bangumi-data + Anime-Lists）、Bangumi 静默涂格子、弹弹play 匹配与 GPU 字形图集弹幕。
- **M4**：用 Demo 做 24 分钟热机测试，并按 `m-series-performance.md` 第 7 节在新机器上复测；研究把 RIFE 的 Encoder / Refine 真正搬到 ANE 上（目前实际跑在 CPU 上，约 8 W）。
