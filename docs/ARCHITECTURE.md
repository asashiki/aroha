# Aroha 架构

Aroha 是以追番为主的通用影音播放器，功能按需加装。目前提供 macOS 版，iPhone、iPad、Windows 和 Android 版在计划中。

```mermaid
flowchart TD
  App[Aroha 应用] --> UI[界面]
  App --> Built[内置模块]
  App --> Script[可下载的模块]
  UI --> Base[播放内核、媒体库、观看记录]
  Built --> Base
  Script --> Base
  Site[aroha.win 模块目录] --> Script
  Room[一起看房间服务器] --> Built
  Engine[aroha-anime-engine] --> Base
```

## 相关仓库

| 仓库 | 内容 |
|---|---|
| [aroha](https://github.com/asashiki/aroha) | 播放器、官网和模块目录 |
| [aroha-anime-engine](https://github.com/asashiki/aroha-anime-engine) | 超分与补帧的源码、模型和 mpv 补丁 |
| [mpv-build](https://github.com/asashiki/mpv-build) | 预先编好的 libmpv，在[上游](https://github.com/edde746/mpv-build)基础上加了上述补丁 |

## 代码分层

低层不引用高层，依赖关系见 `Package.swift`。

| 模块 | 职责 |
|---|---|
| ArohaCore | 媒体模型、Emby / Jellyfin / Plex 客户端、账号、观看记录、缓存、设置、日志 |
| ArohaDesign | 颜色与尺寸、通用组件、图片加载 |
| ArohaPlayer | libmpv 封装、视频画面、播放状态、进度回报。libmpv 只在自己的串行队列上调用，不占用主线程 |
| ArohaPluginSDK | 模块协议、模块清单、扩展位置、脚本运行环境 |
| ArohaUI | 主窗口、首页、媒体库、详情、搜索、设置、模块页、播放界面 |
| ArohaPlugins | 内置模块：超分与补帧、弹幕、Bangumi 追番、离线预补帧、离线下载、一起看 |
| App/ | 装配以上模块，接入应用内更新 |

一起看在 Sources/ArohaPlugins/Together，房间在 Sources/ArohaCore/Watch，观众的操作经 Sources/ArohaPlayer 里的 `RoomPlayer` 传给房间。投屏的代码在 ArohaPlugins 里，还没有启用。

## 跨平台

- 各平台共用脚本模块、模块目录和数据格式。新增字段时要让旧版本仍能读取，接口文档写成对任何平台都成立的要求。
- ArohaCore 和 ArohaPluginSDK 不使用 AppKit。
- 界面、视频画面和 Apple 神经网络引擎属于平台实现，各平台可以不同。

## 模块原则

- 关掉的模块不运行。界面入口、播放事件、轨道来源和后台任务都通过 `PluginContext` 注册，关闭时自动撤销。
- 模块的设置只放在「模块」页，不进主设置。
- 播放器底栏最多放 3 个模块按钮，多出的进入「更多」菜单。

## 发布

只发布正式版。版本内容写在 [CHANGELOG.md](../CHANGELOG.md)，流程见[开发和发布](RELEASING.md)。
