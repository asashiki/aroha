# Aroha v2 — 架构北极星

纯 Swift 6 + SwiftUI/AppKit + libmpv（MPVKit，来自 ../aroha-mpv-build）。无 Kotlin / Gradle / JDK，无 iOS/tvOS 分支，无上游项目名。

## 模块（Package.swift，低层不 import 高层）
| 模块 | 职责 |
|---|---|
| ArohaCore | 模型（MediaItem/Library/PlaybackSource…）、`MediaServerClient` 协议及 Emby/Jellyfin/Plex 实现、`ServerManager`（servers.json + credentials/，兼容 v1）、SQLite 缓存、Settings、Log |
| ArohaDesign | 颜色/尺寸 token、通用组件（海报卡、货架、芯片、毛玻璃面板）、图片加载（Nuke） |
| ArohaPlayer | `MpvEngine`（私有串行队列 + 异步 API，绝不在主线程同步调用 libmpv）、`VideoSurface`（vo=avfoundation）、`PlayerModel`（@Observable 单例）、播放进度回报 |
| ArohaPluginSDK | `ArohaPlugin` 协议、`PluginManifest`、`PluginHost`、扩展槽（Contributions.swift）、`.arohaplugin` 脚本插件（JavaScriptCore） |
| ArohaUI | 主窗口壳（侧栏+路由）、首页、媒体库、详情、搜索、设置、模块中心、播放界面 |
| ArohaPlugins | 内置插件：画质增强、更多滤镜、弹弹play 弹幕、弹幕繁转简、Bangumi 追番、离线预补帧、一起看、离线下载 |
| App/ | 只做装配（注册服务器类型、插件，激活已启用插件） |

## 插件原则
- 关掉 = 零开销：只有开启时才实例化；`PluginContext` 注册的一切（UI 贡献、播放钩子、轨道提供者、任务）在关闭时自动撤销。
- 扩展槽：侧栏页、首页货架、详情徽章/区块、播放底栏按钮（最多 3 个，多余进「…」菜单）、「…」菜单与右键菜单（同一 `PluginMenuItem` 声明）、视频浮层、外挂轨道注入、播放事件钩子、条目右键动作。
- 插件配置只在「模块」页点开配置（`PluginConfigView` 或 manifest 的 `config` 表单自动渲染），主「设置」不放插件配置。

## 设置
通用项（服务器、外观、播放/字幕、截图、缓存/日志、关于）。关于页不提旧项目名，开源许可只列实际打包组件。

## 构建
`Tools/build.sh` → `.dd/Build/Products/Debug/Aroha.app`。单模块：`swift build --target ArohaCore`。

## 参考旧代码（只借逻辑与踩坑，不搬旧壳）
- `../aroha/apple/Plezy/AppKit/Aroha/`：现有 Aroha 模块（Swift）
- `../aroha/apple/Plezy/Shared/Mpv/`、`AppKit/VideoSurface.swift`：mpv 引擎与渲染层
- `../aroha/apple/Plezy/Shared/`：现有界面（视觉参照）；`../aroha/shared/`：Kotlin 业务逻辑（Emby/Plex/Music/LiveTV/WatchTogether/Downloads）
- `../aroha-pending/report/`：v1 验收截图
