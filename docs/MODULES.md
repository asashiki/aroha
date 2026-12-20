# 在 Aroha 发布模块

[模块中心](https://aroha.win/#module-center) 和 Aroha v2.0.6 起的「模块 → 发现」共用[公开目录](../modules/catalog-v2.json)。v2.0.4 和 v2.0.5 读取[兼容目录](../modules/catalog.json)，仅列出适用于旧版的模块。两个目录都使用 `schema: 1`。

打开官网的模块链接可以在 Aroha 中定位到对应模块。选择「安装」后，应用下载并核对脚本，直接启用。「已安装」里可随时配置、关闭或卸载。后续有新版时，在「发现」里点「更新」，保留原来的设置和开关。第一次使用也可以从菜单「模块」进入，无需先登录媒体库。

## 写一个模块

可以从[最小示例](../Examples/hello.arohaplugin)开始。[AniSkip 片头片尾](../modules/aniskip.arohaplugin) 展示了如何按集查询时间段，[动漫滤镜](../modules/filters.arohaplugin) 展示了如何把 GLSL 滤镜加入播放器的「画面」面板。

每个 `.arohaplugin` 目录包含 `manifest.json` 和 `main.js`。给你的模块分配稳定的 ID，例如 `mira.filters`，并填写自己的名字、项目主页和版本。第三方模块请使用自己的命名空间。版本使用点分数字，每次更新都要增大。配置项使用稳定的 key，兼容用户保存的选项。

- [脚本接口 v1](SCRIPT_API.md) 介绍能力声明、播放事件、设置、片段查询和画面滤镜。
- 脚本使用 JavaScriptCore。将脚本和依赖打成一个 UTF-8 的 main.js，最大 1 MiB，不能依赖 Node 或浏览器环境。
- 开发中可在模块页安装本地文件夹。测试完成后先卸载开发副本，再安装同 ID 的目录版。目录版不会覆盖手动安装的模块。

## 提交上架

1. Fork [Aroha](https://github.com/asashiki/aroha)，把可运行的两个文件放在 `modules/你的英文短名.arohaplugin/`。目录名使用小写字母、数字、下划线或连字符。
2. 执行 `node Tools/build-catalog.mjs`，连同生成的 `modules/catalog-v2.json` 和 `modules/catalog.json` 的变更一起提交。用 `node Tools/build-catalog.mjs --check` 核对是否同步。
3. 在 [Pull Request](https://github.com/asashiki/aroha/compare) 说明用途、源码、许可、联网域名、发送的数据及测试方法。若有独立仓库，标明这次发布对应的 tag 或 commit。
4. 维护者检查变更并合并后，GitHub Pages 分发该版本的脚本。后续更新走相同流程，无需重新发布播放器。

应用只从官网目录取包，安装前验证脚本摘要和接口兼容性。摘要用于检测文件与目录是否匹配。脚本能使用播放器暴露的接口，包括网络请求。目录选择人工审核，作者更新自己仓库的内容不会改变已经发布的版本。

## 分享

分享[模块中心](https://aroha.win/#module-center)，或在网页把按钮指向 `aroha://modules/aroha.filters`，把最后一段换成模块 ID。链接仅用于打开对应条目，安装由用户在 Aroha 内发起。
