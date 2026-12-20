# Aroha 脚本接口 v1

脚本包是包含 `manifest.json` 和 `main.js` 的 `.arohaplugin` 文件夹。最小示例见 [hello](../Examples/hello.arohaplugin)，完整的时间段查询见 [AniSkip](../Resources/Plugins/aniskip.arohaplugin)。Mac 端用 JavaScriptCore，脚本不依赖 SwiftUI、DOM 或 Node 模块。

## 版本和能力

- `version` 表示插件版本，整数 `apiVersion` 表示接口版本。未指定的旧包按 v1 运行。安装时宿主核对 `requires` 字符串数组，遇到未知版本或缺少必需能力则拒绝安装。脚本也可以用 `aroha.apiVersion` 和 `aroha.capabilities.includes("markers")` 检测可选能力。
- v1 识别 `settings`、`fetch`、`playback`、`menu`、`overlay.text`、`tracks`、`markers` 和 `mpv`。这些是兼容性声明，不能隔离不可信代码。Mac 版仍支持旧的受限 mpv 命令。可移植脚本通过播放事件和数据回调工作，硬件处理、窗口和图标由宿主实现。非 Apple 宿主可以把 SF Symbol 名映射到本地等价图标。
- `aroha.settings.get(key)` 返回本插件的设置或清单默认值。`aroha.fetch(url, options)` 返回 Promise，结果含数字 `status`、字符串 `text` 与 `headers`。脚本按需处理非 2xx、超时和异常。
- 播放事件以 `willLoad`、`started` 开始。播放中可以收到 `tick`、`seeked`、`paused`、`speed`。结束时可收到 `nearlyFinished` 和 `ended`。请在新一集开始时清理上集状态，失败加载可能没有 `started`。

## 片头片尾

`aroha.markers.provide(fn)` 注册回调，回调可返回数组或 Promise。所有时间单位为片源秒，倍速不改变起止位置。

```js
aroha.markers.provide(async ({ item, duration, missing }) => {
  // item.kind, item.seriesTitle, item.season, item.episode,
  // item.providerIds, item.seasonProviderIds（可缺省）
  if (!missing.includes("intro") || duration <= 94) return [];
  return [{ kind: "intro", start: 4, end: 94 }];
});
```

播放器仅在用户打开相关开关、当前剧集缺少可靠区间时才请求数据。`missing` 是 `intro` 和 `credits` 的子集。宿主校验起止时间和请求是否仍属于当前剧集。已有片源标记优先，回调无结果、过期或被取消时保持播放。宿主绘制倒计时并执行跳转。关闭模块会注销提供方，随应用附带的插件不提供卸载按钮。

## AniSkip

「模块 → AniSkip 片头片尾」可单独关闭。脚本按用户指定的季映射、媒体库本季 MAL 编号、单集元数据的 MAL 编号依次匹配。缺少可信编号、季号或集号时跳过查询。手动映射使用 `媒体库系列名#季号=MAL编号`，如 `进击的巨人#1=16498`，多条用分号分隔。更改后下次加载剧集生效。

请求只发送 MAL 编号、集号、缺少的类型和固定参数 `episodeLength=0`。本地逐段排除时长偏差超过 2 秒、越界或超过 240 秒的区间。相同时长也有可能对应不同剪辑，用户仍能取消跳转。

在仓库根目录执行 `node Examples/check-markers.mjs` 可用模拟网络响应检查同一个发布脚本。该检查覆盖缺少编号、跨季、手动覆盖、请求类型、时长和非法区间。实际设备仍需各自的 JavaScript 宿主和播放器集成。
