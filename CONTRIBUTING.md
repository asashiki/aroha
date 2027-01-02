# 参与 Aroha

欢迎提 issue 和 PR。改动较大时，请先开一个 issue 说说想法。

## 编译和测试

需要 Apple 芯片的 Mac 和 Xcode 26 或更新版本。

```bash
swift test              # 单元测试
Tools/build.sh Debug    # 生成 .dd/Build/Products/Debug/Aroha.app
```

编译出的应用功能完整，包括超分和补帧。这两项的源码在 [aroha-anime-engine](https://github.com/asashiki/aroha-anime-engine)，相关改动请提交到那边。

### 装到自己的 iPhone 或 iPad

手机版还在开发，没有可以直接安装的版本，想先用要自己编译。需要 iOS 或 iPadOS 17.4 以上，以及一个 Apple 账号，免费的也行。

1. 在 Xcode 的「Settings → Accounts」里登录 Apple 账号，用数据线连上设备，在设备上点「信任」。
2. 在设备的「设置 → 隐私与安全性」里打开「开发者模式」，按提示重启。
3. 运行 `Tools/build-mobile.sh`，它会生成 `Mobile/ArohaMobile.xcodeproj`。
4. 用 Xcode 打开这个工程，在 ArohaMobile 的「Signing & Capabilities」里选自己的 Team，把 Bundle Identifier 改成自己的，例如 `com.你的名字.aroha`。
5. 在 Xcode 顶部选中你的设备，点运行。第一次打开前，在设备的「设置 → 通用 → VPN 与设备管理」里信任自己的证书。

想要和正式版一样流畅，在「Product → Scheme → Edit Scheme」里把 Run 的 Build Configuration 改成 Release。用免费账号签名的应用 7 天后打不开，再运行一次就行，设置和登录都还在。重新运行第 3 步的脚本会生成新工程，第 4 步要再做一遍。

## 提交 PR

- 一个 PR 只做一件事，写明改了什么、为什么改、怎么测的。
- GitHub 会自动编译、跑测试，并生成可以下载试用的应用。
- 界面改动请附截图，性能改动请附设备、系统版本和前后数据。
- 版本号和更新日志由维护者在发布时统一写，PR 里不用改。

## 开发其他平台

iPhone、iPad、Android、Windows 和 Linux 版都会在 Aroha 项目里开发，由官方发布。想参与某个平台，请先[开一个 issue](https://github.com/asashiki/aroha/issues/new)，说说想做哪个平台、擅长哪部分，免得重复开发。

各平台共用脚本模块、模块目录和数据格式，界面和视频画面可以各自实现，见[架构](docs/ARCHITECTURE.md#跨平台)。

## 开发模块

模块放在你自己的仓库里，不用提交到这里。写法和发布步骤见 [docs/MODULES.md](docs/MODULES.md)。
