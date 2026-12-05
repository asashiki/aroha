# 第二阶段 M1「可播放的原生壳」· 交接与状态

> 2026-11-30 · Claude Code · 分支 `feat/demo-m1` · 本机 MacBook Air 13″ M5（8 核 GPU / 16GB）· macOS 27.2.1 · Swift 6.4.2（仅 Command Line Tools）· mpv 0.42

## 一句话
M1 的代码全部落地并能构建、打包、运行：libmpv 自建 gpu-next / macvk 窗口播放、默认配方、RIFE（cpu-ane）、HUD、Emby 最薄一层（钥匙串 + SQLite 快照 + PlaybackInfo→302→同 UA）、`aroha` CLI。**M1 已判定完成（2026-12-05）**：链路、HUD、暂停时 CPU、Emby、离线冷启动都达标；「M5 + RIFE 实时 0 延迟帧」未达标，根因是 RIFE 实时吞吐（约 40 ms/帧），已转为 M2 第一项，见「插电复测与 M1 结论」。

## 怎么用
```bash
scripts/build-app.sh            # release 构建 → build/Aroha.app（ad-hoc 签名），并把 CLI 链到 ~/.local/bin/aroha
open build/Aroha.app            # 媒体库窗口：登录 Emby，或「打开文件…」/ 拖入视频
aroha play <文件 | emby-item-id> [--rife] [--recipe m5] [--fs]
aroha doctor [--json] [--watch] # 与 HUD 同源的性能快照，如实报告旁路原因 / 不可见 / 锁屏
aroha recipe list | set <名>    # base / m5 / restore-l / restore-vl
aroha rife on|off|check         # check：准备并校验 RIFE 插件
aroha hud on|off · fullscreen · pause · seek · window-scale · stop · status
aroha library · refresh · series <id> · emby import <json>
swift run aroha-selftest        # 预算模型对照第一阶段校准表（CLT 没有 XCTest，用自检程序代替）
scripts/acceptance.sh           # M1 验收（需要解锁屏幕、窗口在前台，会全屏约 1 分钟）
```
播放窗口快捷键：Space 暂停 · Tab / I 呼出 HUD · F 或双击全屏 · ←→ ±5 秒 · ↑↓ 音量 · 1–4 档位 · R 补帧 · Esc 退出全屏 / 停止 · Q 停止。

## 目录
| 路径 | 内容 |
|---|---|
| `Package.swift` | SwiftPM：CMpv（系统库，链接 /opt/homebrew/lib/libmpv）、ArohaKit、Telemetry、PlayerCore、EmbyKit、ArohaApp、aroha、aroha-selftest |
| `app/Sources/ArohaKit` | 配方（`Recipe.swift`）、预算模型 + Headroom Advisor（`Budget.swift`）、快照结构（`Snapshot.swift`）、Unix socket JSON IPC、路径、日志 |
| `app/Sources/PlayerCore` | `Mpv.swift` libmpv 薄封装；`Player.swift` 播放内核、配方 / RIFE 管线、1 Hz 采样；`Rife.swift` 插件准备 + 生成的 VapourSynth 脚本 |
| `app/Sources/Telemetry` | 进程级 GPU 时间（IOKit 读 AGXDeviceUserClient）、macmon、进程 CPU、屏幕锁定 / 休眠状态 |
| `app/Sources/EmbyKit` | 原生 Emby 客户端（退避重试、同类错误聚合、请求去重）、钥匙串、每服 SQLite、图片缓存 |
| `app/Sources/ArohaApp` | AppDelegate（窗口、按键、IPC、Emby 会话）、HUD 子窗口、首页 / 详情 / 登录（SwiftUI） |
| `cli/Sources/aroha` | CLI |
| `scripts/` | `build-app.sh` 打包签名；`acceptance.sh` 验收 |
| `.artideck/artifacts/artboard/aroha-ui-v1/` | 视觉 artboard：首页（Ambient Aura 悬停）、详情、播放 HUD |

运行时数据都在 `~/Library/Application Support/Aroha/`：`servers.json`（不含令牌）、`libraries/<serverId>.sqlite`、`images/`、`rife/`（从 Tigerest 复制并改签的插件 + 生成的 vpy + stats.json）、`logs/aroha.log`、`logs/mpv.log`（URL 查询串与令牌已脱敏）、`aroha.sock`。shader 从本机 Tigerest profile 读取，RIFE 模型从 Tigerest.app 读取，都不入库。

## 已验证（本会话实测）
| 项 | 结果 | 方法 |
|---|---|---|
| Swift NSApplication + libmpv 自建窗口 | `current-vo=gpu-next`、`current-gpu-context=macvk`、`hwdec=videotoolbox`，vo-passes 有数据 | 屏幕锁定前的 spike（`/tmp/aroha-spike`，与 PlayerCore 同参数） |
| RIFE 图（插件准备 → vpy → 合成） | 96 帧输入 → 192 帧输出，合成率 50%，单帧 20.4 ms（第一阶段为 20.4 ms） | `aroha rife check` 后用 `vspipe` 跑生成的 vpy（合成运动画面，不需要屏幕） |
| Emby 登录 / 首页 | 「猫窝Pro」继续观看 13 项、最近添加 24 项，写入 SQLite 快照；跨重编译读令牌无弹框（同一构建内） | `aroha emby import /tmp/aroha-secret/emby.json` + `aroha library` |
| PlaybackInfo → 302 → 同 UA → mpv | 4K HEVC Remux 成功开流（`VO: [gpu-next] 3840x2160 videotoolbox[nv12]`），从上次进度续播；4K 自动关闭 Anime4K | `aroha play 1713684` + mpv.log |
| 断网冷启动 | 服务器不可达时，启动后 **0.38 s** 即可读到首页快照（含进程启动），重试后标记离线 | 把 servers.json 的地址临时改成不可达地址 |
| 预算模型 | 第一阶段校准表 4 行全部复现，回退 / 升档建议正确 | `swift run aroha-selftest` |
| 锁屏 / 熄屏 | `doctor` 1.5 s 超时后如实报告「屏幕已锁定」；锁屏时拒绝开播 | 本会话全程锁屏 |

## 验收实测（2026-12-02，屏幕解锁后由 Claude Code 运行）
日志：`build/acceptance-20261202-*.log`（不入库）。片源：孤独摇滚 BD OP（1080p，23.976 fps）。

| 验收项 | 结果 | 说明 |
|---|---|---|
| gpu-next / macvk 激活 | ✅ | `vo=gpu-next ctx=macvk api=vulkan`，ICC 自动开 |
| Anime4K 链真实出 Pass | ✅ | 20 个 Anime4K Pass（Clamp / Restore M / Upscale M） |
| 开 RIFE 输出约 47.95 fps、合成率约 49% | ✅ | 47.952 fps，合成率 49.6–50%，插件识别出 5 处切镜 |
| doctor 与 HUD 一致 | ✅（按构造） | 两者读同一个 `PerfSnapshot` |
| 暂停 10 秒后进程 CPU ≈ 0 | ✅ | 1.1–1.2% |
| 呼出 HUD 延迟帧为 0 | ✅ | 窗口和全屏下各测一次，HUD 开 / 关都是 +0 |
| 全屏切换、窗口缩放延迟帧为 0 | ⚠️ 未完全达标 | 原生全屏进 / 出各 +2，所以默认改为 `native-fs=no`：进 +1、出 0；缩放一次 +1 |
| M5 链 + RIFE 持续播放 0 延迟帧 | ❌（本次环境下） | 每 10 秒 27–43 个延迟帧，见下 |

**M5 链 + RIFE 掉帧的分析**（依据：`aroha doctor` 与对照实验）
- RIFE 每合成一帧 46–49 ms，超过 24 fps 下 41.7 ms 的预算。第一阶段同配置是 36 ms；离线 vspipe 单跑是 20.4 ms。
- 对照：只开 M5 链、不开 RIFE，20 秒 0 延迟帧；「底座 + RIFE」时 RIFE 降到 33.5 ms，却仍然每 10 秒 50 个延迟帧。所以瓶颈不只在 GPU。
- 测试时后台很忙：另一个项目（`prelulu-avatar-pipeline`）的两个进程分别占 331% 和 288% CPU，还有 node 108%、WindowServer 37%，另有 Claude、ego、Antigravity 在跑；GPU 一度 94 °C。RIFE 的 Encoder / Refine 跑在 CPU 上，最先被挤占。
- 已排除 App Nap：播放期间已声明 user-initiated / latency-critical activity，结果没有变化（这项改动保留）。
- **结论**：功能链路全部正确生效，但「M5 + RIFE」在 8 核 Air 上本来就只有约 91% 的预算边缘，后台一重就会掉帧。需要在后台安静时重跑 `scripts/acceptance.sh`（脚本开头会记录后台负载，过重时给出警告），才能判定这是环境问题还是 Aroha 内部问题。

## 复测（2026-12-05，后台安静，但后来发现是**电池供电、电量 15%**）
| 实验（bocchi BD OP，全屏，各 15 秒） | 丢帧 | 延迟帧 | RIFE ms/帧 |
|---|---|---|---|
| M5 链，不开 RIFE（display-resample） | 0 | 0 | — |
| M5 + RIFE（display-resample，默认） | 0 | 51–57 | 35–41 |
| 底座 + RIFE（display-resample） | 0 | 80 | 41 |
| M5 + RIFE（video-sync=audio） | 378–565 | 0 | 31 |
| 独立 mpv 命令行，同一 vpy、同样参数 | 结果与 App 里相同 | | |
| vspipe 离线单跑 RIFE | — | — | **30.7**（11-30 插电时为 20.4） |

结论：
- **App 本身没有额外开销**：独立 mpv 的表现与 App 一致；读取 vo-passes 的影响也已排除（`AROHA_PASS_EVERY=0` 时结果相同）。
- **这轮数据不能作为验收依据**：离线 RIFE 从 20.4 ms 慢到 30.7 ms，说明整机在电池低电量下被限速。GPU 每轮都在 20 秒内升到 91–98 °C。第一阶段插电时，同一配置实测是 0 丢帧、0 延迟帧、RIFE 25 ms。
- **`video-sync=audio` 不是解法**：延迟帧变成 0，只是因为迟到的帧被直接丢掉了（每秒丢 25–38 帧），GPU 占用下降也是这个原因。默认已恢复为 `display-resample`。
- 验收脚本现在把「延迟 + 丢帧」一起计数；用电池供电时给出警告。
- 余量管家：实测 ≥ 10 秒、既无延迟帧也无丢帧、且 GPU < 70% 时，以实测为准，不再建议降档；删掉了没有校准过的「> 90 °C 时 θ×0.9」规则。

## 插电复测与 M1 结论（2026-12-05，插电，后台约 127% CPU，冷机 58 °C 起测）
`build/acceptance-20261205-170649.log`：链路 4 项 ✅；暂停时 CPU 0.7% ✅；HUD / 全屏 / 缩放合计 1 帧（缩放时多出 1 帧）；**M5 + RIFE 持续 20 秒，延迟 + 丢帧 70** ❌。

| 对照（插电，冷机起测，15 秒） | 延迟帧 | GPU 满频折算 | RIFE ms/帧 | 15 秒后温度 |
|---|---|---|---|---|
| M5 + RIFE | 51 | 55% | 40.4 | 96 °C |
| 底座 + RIFE | 81 | 33% | 40.5 | 97 °C |
| vspipe 离线单跑 RIFE（不播放） | — | — | 27.0–27.3 | — |

**结论：瓶颈是 RIFE 的实时吞吐，不是 GPU 预算。**
- 开着补帧时，画质降到底座也照样掉帧，所以「降画质、保补帧」这条回退规则在本机无效。
- 在 mpv 实时管线里，RIFE 每帧约 40 ms，紧贴 24 fps 下 41.7 ms 的预算线；离线单跑只要 27 ms。差距出在实时管线（videotoolbox-copy 回读、YUV↔RGBS 转换、`concurrent-frames=2`、与显示渲染争用）和无风扇机身的快速升温（15 秒内到 96 °C）。
- 第一阶段 rt3 曾测得 0/0、RIFE 25 ms，当时的热状态和后台条件无法复现。
- **M1 判定**：外壳、播放链、HUD、Emby、CLI 全部达标，合并。「RIFE 实时 0 延迟帧」转为 M2 的第一项。

## M2 第一项：RIFE 实时吞吐（建议的排查顺序）
1. 在 vpy 里给每个阶段计时（resize→RGBS、RIFE、resize 回 YUV），找出 40 ms 与 27 ms 的差距在哪。
2. 试 `concurrent-frames` 1 / 3 / 4、`core.num_threads`，以及 `hwdec=videotoolbox-copy` 与软解的对比。
3. 输入在 VapourSynth 内保持 YUV，或改用半精度 RGBH，省掉 RGBS 转换。
4. 如果仍不达标：Headroom Advisor 在「开 RIFE、出现延迟、GPU 有余量」时，建议关闭补帧而不是降画质；长期方向仍是把 Encoder / Refine 搬到 ANE（M4）。

## 还没验证
- [ ] 首页 / 详情的真窗口观感
- [ ] 24 分钟热机测试（M4）

## 本会话踩到的坑（新知识）
1. **熄屏 / 锁屏时 mpv 会整体卡住，但音频照放**：VO 线程卡在 `MacCommon.swapBuffer()` 等显示刷新，核心卡在 `vo_wait_frame`，之后所有 libmpv 客户端调用（包括 stop）都排队。对策：锁屏 / 熄屏 / 系统睡眠通知时先暂停；锁屏时拒绝开播；所有 libmpv 调用不在主线程；快照带超时。
2. **主线程绝不能同步等 libmpv**：macvk VO 会 `DispatchQueue.main.sync`，主线程一等就死锁。PlayerCore 的公开 API 全部异步，HUD 由内核推送快照。
3. **钥匙串**：ad-hoc 签名每次构建身份都变，读取旧构建写的条目会等授权框；长时间锁屏后连写入也会挂起。对策：钥匙串操作一律后台 + 超时；每次登录写新条目（`tokenRef` 记在 servers.json）；读不到就离线显示快照并提示重新登录。主人正常使用时，新构建第一次启动会弹一次授权框，选「始终允许」即可。
4. **只有 Command Line Tools**：SwiftUI 的 `@State`、swift-testing 的 `@Test` 都依赖 Xcode 才有的宏插件，XCTest 也没有。用 `@Local`（StateObject 包装）代替 `@State`，用 `aroha-selftest` 可执行程序代替测试目标。
5. **大小写不敏感文件系统**：可执行产物 `Aroha` 与 `aroha` 会互相覆盖：App 产物叫 `ArohaApp`，CLI 放在 `Aroha.app/Contents/Helpers/aroha`。
6. brew 版 mpv 通过 `VSSCRIPT_PATH` 找 VSScript，App 启动时自动设置，不需要软链接。
7. `vo-passes` 每个 Pass 的 `count` 在 mpv 环形缓冲满（256）后就不再变化，不能用来判断「窗口是否在呈现」，要改看 `last`。
8. 原生全屏（native-fs）每次切换都会产生约 2 个延迟帧；`native-fs=no` 时 ≤ 1 个，且不新建 Space。代价是全屏窗口可能被别的 App 盖住，所以开播时要主动激活 App、把窗口提到最前。
9. Emby 连接经过本机代理时 TLS 偶发 -1200，退避重试有效（实测几次都在 10–60 秒内自愈）。

## 已知限制 / 待办
- Headroom Advisor 只给建议，不自动降档；θ 的温度修正是启发式（GPU > 90 °C 时 ×0.9），未校准。
- 非恒定帧率检测是启发式：容器帧率不在 23.976 / 24 / 25 / 29.97 / 30 时判定「无法确认 CFR」并旁路 RIFE。
- 详情页只做了选集与续播；搜索、多服切换 UI、FTS5、弹幕、Bangumi、字幕均不在 M1（接口预留在快照 / IPC 层）。
- 测试副作用：锁屏下那次 Emby 试播，音频时钟在走，把《学生会也有洞！》第 2 话的观看进度从 19% 推到约 23%（前进约 50 秒）。
- 旧构建留下的钥匙串条目（service `win.aroha.emby`）可在「钥匙串访问」里删除，不影响使用。

## 下一步
1. 在后台安静时（关掉其他 Agent 的重任务）重跑 `scripts/acceptance.sh`，确认 M5 + RIFE 能否 0 延迟帧；如果仍然掉帧，用 `aroha set` 试 `video-sync=audio`，以及 vapoursynth 的 `buffered-frames` / `concurrent-frames`。
2. 根据真窗口观感微调首页 / 详情 / HUD；确认 HUD 在原生全屏中的行为。
3. 进入 M2（多服 + FTS5 搜索、Visual Tinker 暂停帧 A/B）前，先做 24 分钟热机测试。
