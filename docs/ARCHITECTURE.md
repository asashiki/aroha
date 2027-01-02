# Aroha 架构

Aroha 是以追番为主的通用影音播放器，功能按需加装。目前提供 macOS 版，iPhone 和 iPad 版正在开发，Android、Windows 和 Linux 版在计划中。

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
| ArohaCore | 媒体模型、Emby / Jellyfin / Plex 客户端、文件夹 / SMB / WebDAV 媒体库、账号、观看记录、缓存、设置、AI 服务、日志 |
| ArohaDesign | 颜色与尺寸、通用组件、图片加载 |
| ArohaControl | 应用和 `aroha` 命令行工具之间的约定，不引用其他模块 |
| ArohaPlayer | libmpv 封装、视频画面、播放状态、进度回报、读取字幕和对白。libmpv 只在自己的串行队列上调用，不占用主线程 |
| ArohaPluginSDK | 模块协议、模块清单、扩展位置、脚本运行环境 |
| ArohaBangumi | Bangumi 的账号、在看列表、条目匹配和进度同步，Mac 和手机共用，不含界面 |
| ArohaTogether | 一起看的房间、找同一集，Mac 和手机共用，不含界面。连麦控制只编进 Mac，免得手机包多 13 MB |
| ArohaUI | 主窗口、首页、媒体库、详情、搜索、设置、模块页，以及单独的播放窗口 |
| ArohaPlugins | 内置模块：超分与补帧、弹幕、Bangumi 追番、离线预补帧、离线下载、一起看、终端与 Agent 控制、语音口令 |
| App/ | 装配以上模块，接入应用内更新 |

一起看在 Sources/ArohaPlugins/Together，房间在 Sources/ArohaCore/Watch，观众的操作经 Sources/ArohaPlayer 里的 `RoomPlayer` 传给房间。投屏的代码在 ArohaPlugins 里，还没有启用。

片源有三类：媒体服务器、直接打开的视频，以及用文件夹、SMB 或 WebDAV 建的库。库在 Sources/ArohaCore/Library，和服务器一样是一个账号，界面都经 `MediaServerClient` 读取。

读整条字幕和识别对白不经过 libmpv：ArohaPlayer 里的 `FilmSubtitles` 和 `FilmAudio` 用 FFmpeg 另开连接读影片。播放器缓冲不够时它们先停下，另开的连接不带播放会话的编号，也不上报进度。

AI 服务是 ArohaCore 里的 `AIService`，支持 OpenAI 和接口相同的服务。模块通过它提问，拿不到地址和密钥。识别语音还可以由本机完成，Mac 和手机都行，见 `LocalSpeech`：引擎是 [TinyASR](https://github.com/asashiki/tinyasr/tree/aroha)，随应用一起编译，模型在第一次用到时从它的 Release 下载并核对 sha256。

翻译还可以交给 macOS 15 和 iOS 18 起自带的翻译，见 ArohaPluginSDK 里的 `SystemTranslation`。系统只把翻译会话交给窗口里的视图，也由它询问要不要下载语言包，所以窗口里放着一个 `SystemTranslationHost`，请求排队逐个处理。

影片在自己的窗口里播放（`PlayerWindow`），主窗口照常可用，关掉它也不影响播放。所有影片共用这一个窗口，关掉它就停止播放；音乐仍在主窗口底部播放。`SystemTranslationHost`、一起看的邀请等只能有一份的界面，放片时在播放窗口，其余时候在主窗口。模块的快捷键如果是给影片用的，要先确认按键来自 `PlayerModel.window`。

颜色、字号、圆角和动画集中在 ArohaDesign，按用途命名，界面和内置模块从 `Theme`、`Radius`、`FontSize`、`Motion` 取用，不直接写数值。播放器和它的面板固定为深色，颜色单独放在 `Theme.Panel`。字幕、弹幕、年度回顾的画面和模块的代表色除外。

皮肤（`Skin.swift`）决定颜色和圆角的圆润程度，还可以带一张插图，由 `PageBackground` 画在各个页面后面。字号和动画在所有皮肤里都一样。`Theme` 和 `Radius` 读取当前皮肤，所以切换后正在显示的界面会一起变。加一套皮肤只要多写一份 `Skin`。内置模块通过 `PluginContext.add(_:)`、脚本模块通过 `aroha.skins.add` 提供皮肤，模块关闭后换回默认皮肤，重新打开时恢复。

脚本在首页、详情页和播放器里的位置见 ArohaPluginSDK 里的 `ScriptPlaces`。它们和侧边栏页面一样是 `ScriptPage`，只是外框不同。

截图的 PNG 里记有作品名、季、集、播放位置（秒）和 Bangumi、TMDB、TVDB、IMDb、AniDB 编号，见 ArohaPlayer 里的 `ScreenshotMetadata`。不含服务器地址、登录信息和文件路径。直接打开的文件和片源库里没有匹配到作品的视频，只有文件名能认出集数或发布信息时才记作品名。跳转没有完成时不记播放位置。

## 动作

播放、跳转、换集、截图、查询状态等操作都可以按名称调用，入口是 ArohaPlayer 里的 `PlayerActions`。它只是一张表，没人调用时不运行任何东西。窗口的动作由 ArohaUI 登记，弹幕、超分和补帧的动作由各自的模块通过 `PluginContext` 登记，模块关闭时一起移除。在一起看的房间里，动作和按钮一样先交给房间。

每个动作带有几句口语说法和对应的参数，以及执行前要多确定（`certainty`）：暂停、截图、跳转这类可以直接执行，换片和关闭要很确定。`PlayerActions.changes()` 在状态变化时送出新的状态，没人订阅时不运行。

「语音口令」模块按这些说法执行动作，源码在 Sources/ArohaPlugins/VoiceCommands。新增动作只要写上 `phrases`，就能用嘴说，不用改这个模块。脚本模块用 `aroha.actions.add` 登记动作，见 ArohaPluginSDK 里的 `ScriptActions` 和[脚本接口](SCRIPT_API.md#动作和口令)。

- **听**：ArohaVoice 里的 `CommandMicrophone` 只在有内容打开时开麦克风，外放时由系统去掉这台 Mac 放出的声音。`UtteranceCutter` 按停顿切出短句，超过 6 秒的整段不要。在一起看的房间里不听。
- **识别**：ArohaCore 里的 `CommandSpeech`，用中文模型在本机识别，声音不保存、不上传，听到的内容不写日志。
- **选动作**：`CommandMatcher` 按不带声调的拼音比对整句话，所以同音错字也算对。说法里的数字代表任意数字，「快进三十秒」也认「快进一分半」。换片和关闭必须逐字一致。外放时，刚出现在字幕里的话不执行。
- **Jev**：默认关闭。打开并在「AI 服务」里填了判断模型后，没对上说法的文字才发给它，见 `JevChooser`。换片和关闭不经过它。

「终端与 Agent 控制」模块让用户自己的程序调用这张表。它在应用数据文件夹的 `control` 里建一个只有当前用户能访问的套接字文件，不使用网络端口，模块关闭或应用退出时删除。命令行工具在 `Aroha.app/Contents/Helpers/aroha`，源码在 Sources/aroha-cli 和 Sources/ArohaControl，用法见[给 Agent 的说明](../Resources/agent-skill/aroha/SKILL.md)。

## 跨平台

- 各平台共用脚本模块、模块目录和数据格式。新增字段时要让旧版本仍能读取，接口文档写成对任何平台都成立的要求。
- ArohaCore 和 ArohaPluginSDK 不使用 AppKit。
- 界面、视频画面和 Apple 神经网络引擎属于平台实现，各平台可以不同。

## 模块原则

- 能放到「发现」里、可以热插拔的功能，就做成模块；只有必须内置的才内置，比如要用播放内核或系统原生接口的。
- 关掉的模块不运行。界面入口、播放事件、轨道来源和后台任务都通过 `PluginContext` 注册，关闭时自动撤销。
- 弹幕、超分与补帧、Bangumi 追番对新用户默认关闭。从旧版升级的用户保持原来的开关，没有动过开关的继续开启。是否为新用户只在第一次启动时判断一次，见 ArohaPluginSDK 里的 `ModuleDefaults`。
- 模块的设置只放在「模块」页，不进主设置，只有几个模块共用的 AI 服务例外。
- 播放器底栏最多放 3 个模块按钮，多出的进入「更多」菜单。

## 发布

只发布正式版。版本内容写在 [CHANGELOG.md](../CHANGELOG.md)，流程见[开发和发布](RELEASING.md)。
