# 第二阶段 M1「可播放的原生壳」· 交接与状态

> 2026-11-30 · Claude Code · 分支 `feat/demo-m1` · 本机 MacBook Air 13″ M5（8 核 GPU / 16GB）· macOS 27.2.1 · Swift 6.4.2（仅 Command Line Tools）· mpv 0.42

## 一句话
M1 的代码全部落地并能构建、打包、运行：libmpv 自建 gpu-next / macvk 窗口播放、默认配方、RIFE（cpu-ane）、HUD、Emby 最薄一层（钥匙串 + SQLite 快照 + PlaybackInfo→302→同 UA）、`aroha` CLI。**需要屏幕亮着的验收项还没跑**：本会话进行时屏幕一直锁定、显示器休眠，macOS 不呈现 Metal 画面。解锁后运行 `scripts/acceptance.sh` 即可补齐。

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

## 还没验证（需要屏幕亮着 —— 跑 `scripts/acceptance.sh`）
- [ ] 同一 BD 片源：Anime4K 链实际出 Pass；开 RIFE 时输出约 47.95 fps、合成率约 49%；doctor 与 HUD 数字一致
- [ ] 呼出 HUD、全屏切换、窗口缩放时延迟帧为 0
- [ ] 暂停 10 秒后进程 CPU 接近 0%
- [ ] HUD 子窗口在原生全屏 Space 中是否跟随（`fullScreenAuxiliary` 已设；若不跟随，改 mpv `native-fs=no`）
- [ ] 首页 / 详情 / HUD 真窗口观感（目前只用 ImageRenderer 离屏渲染核对过首页与 HUD 布局）
- [ ] 24 分钟热机测试（M4）

## 本会话踩到的坑（新知识）
1. **熄屏 / 锁屏时 mpv 会整体卡住，但音频照放**：VO 线程卡在 `MacCommon.swapBuffer()` 等显示刷新，核心卡在 `vo_wait_frame`，之后所有 libmpv 客户端调用（包括 stop）都排队。对策：锁屏 / 熄屏 / 系统睡眠通知时先暂停；锁屏时拒绝开播；所有 libmpv 调用不在主线程；快照带超时。
2. **主线程绝不能同步等 libmpv**：macvk VO 会 `DispatchQueue.main.sync`，主线程一等就死锁。PlayerCore 的公开 API 全部异步，HUD 由内核推送快照。
3. **钥匙串**：ad-hoc 签名每次构建身份都变，读取旧构建写的条目会等授权框；长时间锁屏后连写入也会挂起。对策：钥匙串操作一律后台 + 超时；每次登录写新条目（`tokenRef` 记在 servers.json）；读不到就离线显示快照并提示重新登录。主人正常使用时，新构建第一次启动会弹一次授权框，选「始终允许」即可。
4. **只有 Command Line Tools**：SwiftUI 的 `@State`、swift-testing 的 `@Test` 都依赖 Xcode 才有的宏插件，XCTest 也没有。用 `@Local`（StateObject 包装）代替 `@State`，用 `aroha-selftest` 可执行程序代替测试目标。
5. **大小写不敏感文件系统**：可执行产物 `Aroha` 与 `aroha` 会互相覆盖：App 产物叫 `ArohaApp`，CLI 放在 `Aroha.app/Contents/Helpers/aroha`。
6. brew 版 mpv 通过 `VSSCRIPT_PATH` 找 VSScript，App 启动时自动设置，不需要软链接。
7. Emby 连接经过本机代理时 TLS 偶发 -1200，退避重试有效（实测几次都在 10–60 秒内自愈）。

## 已知限制 / 待办
- Headroom Advisor 只给建议，不自动降档；θ 的温度修正是启发式（GPU > 90 °C 时 ×0.9），未校准。
- 非恒定帧率检测是启发式：容器帧率不在 23.976 / 24 / 25 / 29.97 / 30 时判定「无法确认 CFR」并旁路 RIFE。
- 详情页只做了选集与续播；搜索、多服切换 UI、FTS5、弹幕、Bangumi、字幕均不在 M1（接口预留在快照 / IPC 层）。
- 测试副作用：锁屏下那次 Emby 试播，音频时钟在走，把《学生会也有洞！》第 2 话的观看进度从 19% 推到约 23%（前进约 50 秒）。
- 旧构建留下的钥匙串条目（service `win.aroha.emby`）可在「钥匙串访问」里删除，不影响使用。

## 下一步
1. 主人解锁屏幕、离开电脑约 1 分钟：`scripts/acceptance.sh`，把结果（`build/acceptance-*.log/json`）贴进本文档「还没验证」一节。
2. 根据真窗口观感微调首页 / 详情 / HUD；确认 HUD 在原生全屏中的行为。
3. 进入 M2（多服 + FTS5 搜索、Visual Tinker 暂停帧 A/B）前，先做 24 分钟热机测试。
