# 参与 Aroha

欢迎提 issue 和 PR。改动较大时，请先开一个 issue 说说想法。

## 编译和测试

需要 Apple 芯片的 Mac 和 Xcode 26 或更新版本。

```bash
swift test              # 单元测试
Tools/build.sh Debug    # 生成 .dd/Build/Products/Debug/Aroha.app
```

编译出的应用功能完整，包括超分和补帧。这两项的源码在 [aroha-anime-engine](https://github.com/asashiki/aroha-anime-engine)，相关改动请提交到那边。

## 提交 PR

- 一个 PR 只做一件事，写明改了什么、为什么改、怎么测的。
- GitHub 会自动编译、跑测试，并生成可以下载试用的应用。
- 界面改动请附截图，性能改动请附设备、系统版本和前后数据。
- 版本号和更新日志由维护者在发布时统一写，PR 里不用改。

## 开发模块

模块放在你自己的仓库里，不用提交到这里。写法和发布步骤见 [docs/MODULES.md](docs/MODULES.md)。
