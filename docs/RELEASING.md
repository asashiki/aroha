# 开发和发布

给维护者看的流程。只想改代码，看[参与指南](../CONTRIBUTING.md)就够了。

## 改了什么，要不要发新版

| 改动 | 发新版 | 用户怎么拿到 |
| --- | :---: | --- |
| `modules/` 里的模块 | 不用 | 调大模块的 `version`，合并后应用在后台自动更新（2.2.0 和更早的版本要在「发现」里点「更新」） |
| 官网、模块目录 | 不用 | 合并后自动发布 |
| 房间服务器 `Server/watch` | 不用 | 在该目录运行 `node setup.js deploy` |
| 应用本体和内置模块 | 要 | 应用自动更新 |

## 版本号

三段数字，不带后缀，只发正式版：

- **第三位**：修问题，例如 2.2.1。几个小问题攒一批再发，崩溃和无法播放修好就发。
- **第二位**：新功能，例如 2.3.0。
- **第一位**：不兼容的大改动。

构建号每次发布加 1，不重复使用。

## 日常开发

1. 从 `main` 开分支，不直接改 `main`：推送到 `main` 会立刻更新官网和模块目录。
2. 开 PR。GitHub 会跑测试，并编译出和正式版一样的应用。
3. 在 PR 的「Release build」运行页面下载 `Aroha-macOS-…`，试用后再合并。它和已安装的 Aroha 共用设置和记录，试用前先退出原来的应用。

本机不用编译 Release。只想快速看效果时，用 `Tools/build.sh Debug`。

## 发布 macOS 版

1. 在 PR 里写好 `CHANGELOG.md`，在 `project.yml` 里调大版本号和构建号，合并到 `main`。
2. 等 `main` 上的 CI 和 Release build 都通过。
3. 在存有更新签名密钥的 Mac 上切到这个提交，运行：

   ```bash
   Tools/package-release.sh                            # 取回 GitHub 编译的应用，打包并签名
   Tools/check-playback.sh build/v版本-构建号            # 检查超分、补帧、丢帧和音画同步
   Tools/publish-release.sh build/v版本-构建号           # 检查并预览发布说明
   Tools/publish-release.sh build/v版本-构建号 --publish # 发布
   ```

发布后，所有开着自动更新的用户都会收到。打包到发布之间不能有新提交。

签名密钥只在维护者的钥匙串里，不上传。它和 Apple 的开发者签名是两回事：现在的安装包用临时签名，权限文件是 `App/ArohaLocal.entitlements`；换成 Developer ID 后，要改用 `App/Aroha.entitlements`。

## 播放内核

所有编译都使用 [asashiki/mpv-build](https://github.com/asashiki/mpv-build) 里预先编好的 libmpv，带有 [aroha-anime-engine](https://github.com/asashiki/aroha-anime-engine) 的两份补丁。更新步骤：

1. 在 `mpv-build` 的 `aroha` 分支更新补丁，按那里的说明编译，把新的 `Libmpv.xcframework.zip` 发成新的 Release，不覆盖旧的。
2. 更新那个分支 `Package.swift` 里的地址和校验值。
3. 更新本仓库 `Package.swift` 里的提交号。macOS 的文件有变化时，再更新 `Tools/verify-release-engine.sh` 里的引擎提交和校验值。
4. 运行联合版本测试，确认 FFmpeg、libmpv、`aroha-anime-engine` 和应用端接口一致：

   ```bash
   Tools/test-joint-stack.sh                            # ABI、vtinterp/着色器与多格式回归
   Tools/test-joint-stack.sh --app path/to/Aroha.app    # 再加上真实应用的包体、ANE 与 GLSL 检查
   ```

本机试验时，用 `AROHA_MPV_PATH` 指向自己的 `mpv-build` 文件夹。

## 增加其他平台

- 模块、模块目录和房间协议是共用的，改动时要让已经发布的版本仍能使用。
- 各平台的应用单独编译。安装包文件名写明平台，例如 `Aroha-2.2.0-macOS-arm64.dmg`。
- macOS 的应用从最新的 Release 读取更新。在其他平台发布之前，要先把各平台的更新地址分开，否则只发其他平台的版本会让 macOS 找不到更新。
