# Aroha

Aroha 是 [Plezy](https://github.com/edde746/plezy) 3.0.0-beta.4 的分支（GPL-3.0），目前只做 macOS。在 Plezy 的基础上增加了：

- 画质链：着色器配方、自动选档、系统补帧（默认关闭）、和原画的 A/B 对比，菜单放在控制栏里，具体数字只在调试 HUD 中显示；
- 弹弹play 弹幕：下载即可用，默认经 [danmaku-anywhere](https://github.com/Mr-Quin/danmaku-anywhere) 提供的弹弹play 镜像获取（感谢作者），按标题和季数自动匹配；提供 AnimacX 那一套设置、弹幕列表，没匹配上时可以手动搜索。也可以改用自建的 [danmu_api](https://github.com/huangxd-/danmu_api) 中转：在 `~/Library/Application Support/Aroha/danmu_relay.json` 写入 `{"url": "…", "token": "…"}`，中转连不上时会自动退回镜像；
- Bangumi：在 设置 → 服务 里分步填写令牌；详情页显示评分和进度；追番页点进去直接打开 Emby 详情；播放到 90% 自动标记看过。

Aroha 自己的代码在 `apple/Plezy/AppKit/Aroha/`。对 Plezy 原有文件的改动，看这个分支的第二个提交和第一个（上游原样）之间的 diff。

构建步骤：

1. `aroha/build-libmpv.sh`：在 Plezy 固定的 mpv-build 版本上加 `mpv/9001-aroha-vf-vtinterp.patch`，编出 libmpv。
2. 在 `apple/` 下运行 `xcodegen generate`，然后用 Xcode 构建 `Plezy-macOS` 这个 scheme（需要 JDK，用来构建 PlezyKit）。
