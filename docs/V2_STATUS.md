# Aroha v2 状态（2026-12-09 凌晨）

纯 Swift 重写，目录 `~/Project/Aroha/aroha-v2`（独立 git，本地 main，未推送，**未覆盖主仓库**）。构建：`Tools/build.sh [Debug|Release]`。

## 对比 v1（实测）
| | v1 | v2 |
|---|---|---|
| 代码 | 6.5 万行 Swift + 15.4 万行 Kotlin | ~2 万行 Swift（103 个文件），0 Kotlin |
| 工具链 | JDK + Gradle + Kotlin/Native + SKIE + Xcode | 仅 Xcode / SwiftPM |
| Debug 包 | 240 MB | 96 MB |
| Release 包 | — | 83 MB（二进制 57 MB，主要是 MPVKit） |
| 冷启动到出窗口 | 未测 | ~1.5 s（含 `open` 开销） |
| 首页空闲内存 | 未测 | ~210 MB；播放一集后回首页 ~240 MB |

## 已在真实 App 里点过的
首页（继续观看 / 追番 / 最新货架，真实 Emby 数据）→ 点继续观看直接续播 → 4K HEVC 播放、字幕、弹弹play 弹幕（3983 条）、底栏控件、静音 → Esc 回首页；详情页（季/集、演员、bgm 评分与集数格子）；模块页；关掉 Bangumi 后侧栏「追番」立即消失、打开即恢复。单测 20 个全过。各 agent 另做了无界面实测（Emby/Jellyfin demo API、mpv 引擎 14 项、弹幕匹配、Bangumi 读取、一起看 Bonjour/中继、下载断点续传、投屏配对加密、JS 脚本插件）。

## 没验证 / 没做
- 没有测试数据：Plex 服务器、Live TV、音乐库、片头片尾标记。
- 真机交互没点全：右键菜单、各弹窗、快捷键、全屏、画中画、HDR、浅色模式、无服务器时的欢迎页、安装本地插件。
- 两台 Mac 之间的投屏 / 一起看；AirPlay 音频切换；离线预补帧实际编码；vtinterp 补帧实际效果。
- 未实现：按片源切换刷新率（`matchRefreshRate`）、截图水印（设置里已隐藏该开关）。
- 测试副作用：Emby 上《学生会也有洞！》S1E5、《美食令》S2E3 的续播点被测试播放改动过；Jellyfin 公开 demo 一部电影续播点清零。

## 下一步（等主人看过）
1. 主人实际用一遍，列视觉细节（如左上角图标、边距）。
2. 确认后用 v2 覆盖主仓库 `aroha`（目前没动主仓库）。
