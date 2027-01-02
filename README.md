<div align="center">

<img src="https://aroha.win/docs/screenshots/aroha.svg" width="96" height="96" alt="Aroha 小电视">

# Aroha

**以追番为主的影音播放器，功能按需加装**

本地视频和媒体库，打开就能看。弹幕、追番、超分补帧、一起看，想用哪个开哪个。

目前有 macOS 版，iPhone 和 iPad 版正在开发。Android、Windows 和 Linux 也会有官方版本，正在计划中。

[**下载**](https://github.com/asashiki/aroha/releases/latest) ·
[官网](https://aroha.win) ·
[宣传片](https://aroha.win/videos/aroha.mp4) ·
[模块中心](https://aroha.win/#module-center) ·
[更新日志](CHANGELOG.md)

<img src="https://aroha.win/docs/screenshots/home.webp" alt="Aroha 首页：继续观看、追番进度和媒体库最新内容">

</div>

## 能做什么

| 媒体库 | 番剧时间表 |
| :---: | :---: |
| <img src="https://aroha.win/docs/screenshots/detail.webp" alt="作品详情页，按季选集"> | <img src="https://aroha.win/docs/screenshots/schedule.webp" alt="番剧时间表，按天列出更新的番"> |
| 连接 Emby、Jellyfin 或 Plex，从上次停下的地方继续 | 每天更新什么一眼看到，突出你在追的 |

- **媒体库**　没有媒体服务器，也能直接添加文件夹、SMB 和 WebDAV。
- **播放**　支持 H.264、HEVC、AV1、HDR、ASS 特效字幕和双字幕。可以跳过片头片尾、自动连播。
- **弹幕**　自动匹配剧集，避开字幕，也能手动换源。
- **追番**　同步 Bangumi 进度，看完自动标记。
- **画面**　为动画准备的超分和补帧，每部番可以单独设置。
- **一起看**　最多 4 个人同步看同一集，可以连麦和打字。
- **自动追番**　选一部番，新一集出来就自动下载。

<img src="https://aroha.win/docs/screenshots/player.webp" alt="Aroha 的播放界面">

## 下载

| 平台 | 状态 |
| --- | --- |
| **macOS** | [下载最新版](https://github.com/asashiki/aroha/releases/latest)，需要 Apple 芯片和 macOS 14 或更新版本 |
| iPhone、iPad | 开发中，可以[自己编译安装](CONTRIBUTING.md#装到自己的-iphone-或-ipad) |
| Android | 计划中 |
| Windows | 计划中 |
| Linux | 计划中 |

这些版本都由 Aroha 官方开发。先做好 macOS 版，再做其他平台，Linux 版排在最后。想一起做，见[参与指南](CONTRIBUTING.md#开发其他平台)。

macOS 版下载文件名以 `-macOS-arm64.dmg` 结尾的安装包，打开后把 Aroha 拖进「应用程序」。以后的新版本会自动更新，也可以在「设置 → 关于」里关掉。

<details>
<summary>第一次打开时提示无法验证开发者</summary>

安装包还没有经过 Apple 公证。确认是从这里下载的，再按 [Apple 的说明](https://support.apple.com/zh-cn/102445)在「系统设置 → 隐私与安全性」里允许打开。

想核对文件，可以在终端输入 `shasum -a 256 `，拖入安装包后按回车，与同一版本的 [SHA256SUMS.txt](https://github.com/asashiki/aroha/releases/latest/download/SHA256SUMS.txt) 比对。提示文件损坏时，先重新下载。

从 2.0.0 升级要手动替换一次应用，设置不会丢。

</details>

## 模块

不需要的功能可以关掉，关掉就不运行。下面八个随应用附带：

| 模块 | 默认 | 用途 |
| --- | :---: | --- |
| 超分与补帧 | 关 | 实时增强动画画面，可以和原画对比 |
| 弹幕 | 关 | 弹弹play 和自建弹幕源 |
| Bangumi 追番 | 关 | 追番列表、评分和进度同步 |
| 离线预补帧 | 关 | 提前补好帧，播放时更省电 |
| 离线下载 | 关 | 把剧集存到本机 |
| 一起看 | 关 | 和朋友同步观看。连麦时彼此能看到 IP 地址 |
| 语音口令 | 关 | 直接说「截图」「暂停」「快进三十秒」。在本机识别，声音不上传 |
| 终端与 Agent 控制 | 关 | 让终端和你的 AI 助手用命令打开影片、控制播放 |

其余的在「模块 → 发现」里安装，装好就能用：

| 模块 | 用途 |
| --- | --- |
| [番剧时间表](modules/schedule.arohaplugin) | 从今天往下列出每天更新的番 |
| [观看统计](modules/stats.arohaplugin) | 按周、月、年看自己的观看记录，可以生成分享图 |
| [动画评分排行](modules/ratings.arohaplugin) | 对比 Bangumi、AniList 和 MAL 对每季动画的评分 |
| [自动追番](modules/anirss.arohaplugin) | 新一集出来就自动下载。下载时会同时上传给别人，退出 Aroha 就停 |
| [字幕翻译](modules/subtitle-translate.arohaplugin) | 用 macOS 自带的翻译或你的 AI 服务，把字幕翻译成别的语言。可以显示双语，也能翻译弹幕 |
| [语音识别字幕](modules/speech-subtitles.arohaplugin) | 把影片里的对白识别成原文字幕，可以在本机识别，也可以用你的 AI 服务 |
| [AniSkip 片头片尾](modules/aniskip.arohaplugin) | 片源没有标记时，也能跳过片头片尾 |
| [动漫滤镜](modules/filters.arohaplugin) | 赛璐璐和油画两种画风 |

<details>
<summary>看看滤镜效果</summary>

| 原画 | 赛璐璐 | 油画 |
| :---: | :---: | :---: |
| [![原画](https://aroha.win/docs/screenshots/original.png)](https://aroha.win/docs/screenshots/original.png) | [![赛璐璐](https://aroha.win/docs/screenshots/cel.png)](https://aroha.win/docs/screenshots/cel.png) | [![油画](https://aroha.win/docs/screenshots/oil.png)](https://aroha.win/docs/screenshots/oil.png) |

</details>

想自己写一个？从[最小示例](Examples/hello.arohaplugin)开始，照着[上架指南](docs/MODULES.md)发布，不用申请。还在计划中的模块列在[官网](https://aroha.win/#roadmap)。

## 隐私

观看记录只存在本机，不会上传到 Aroha 的服务器。进度会同步到你自己连接的媒体服务器和 Bangumi。

<details>
<summary>记录了什么，存在哪里</summary>

播放器保存片名（本地视频用文件名）、季集、题材、年份、观看时段、倍速、进度和是否看完。来自媒体库的影片还会保存服务器、条目和剧集的编号，以及 TMDB、Bangumi 等外部编号，重建媒体库或更换服务器后仍能认出同一部作品。记录里没有播放地址、完整文件路径和登录凭据。

播放到 90% 后再正常播放几秒，或者播到片尾后跳过，就算看过，直接拖过去不算。断网时先存在本机，恢复后再同步。在线弹幕和 AniSkip 会访问各自的服务。识别你添加的文件夹时，会用文件名里的片名查询 Bangumi。用 AI 服务翻译和识别对白时，字幕、弹幕文字或影片的声音会发给你在设置里填的服务。用系统翻译和本机识别时，文字和声音不离开这台 Mac，只在第一次下载语言包和模型。

macOS 上的记录在 `~/Library/Application Support/Aroha/viewing-history.sqlite`，作品和看过标记在同一文件夹的 `works.sqlite`。更换应用和清理缓存时会保留。

</details>

## 参与

遇到问题，欢迎[提 issue](https://github.com/asashiki/aroha/issues/new?template=bug.yml)。想要新功能，可以在[官网的开发路线](https://aroha.win/#roadmap)里留言，不用登录，也可以[在 GitHub 上提](https://github.com/asashiki/aroha/issues/new?template=feature.yml)。想改代码，先看[参与指南](CONTRIBUTING.md)和[架构](docs/ARCHITECTURE.md)。

画面增强的源码在 [aroha-anime-engine](https://github.com/asashiki/aroha-anime-engine)，播放内核是 [mpv](https://mpv.io)。

本项目使用 [GPL-3.0](LICENSE) 许可证。
