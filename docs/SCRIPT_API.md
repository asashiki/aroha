# Aroha 脚本接口 v1

脚本包是包含 `manifest.json` 和 `main.js` 的 `.arohaplugin` 文件夹。最小示例见 [hello](../Examples/hello.arohaplugin)。Mac 端用 JavaScriptCore，脚本不依赖 SwiftUI、DOM 或 Node 模块。

## 版本和能力

- `version` 表示插件版本，整数 `apiVersion` 表示接口版本。未指定的旧包按 v1 运行。安装时宿主核对 `requires` 字符串数组，遇到未知版本或缺少必需能力则拒绝安装。脚本也可以用 `aroha.apiVersion` 和 `aroha.capabilities.includes("markers")` 检测可选能力。
- v1 识别 `settings`、`fetch`、`playback`、`menu`、`overlay.text`、`tracks`、`markers` 和 `mpv`。Aroha v2.0.6 新增 `video.filters`。这些是兼容性声明，不能隔离不可信代码。Mac 版仍支持旧的受限 mpv 命令。可移植脚本通过播放事件和数据回调工作，硬件处理、窗口和图标由宿主实现。非 Apple 宿主可以把 SF Symbol 名映射到本地等价图标。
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

播放器仅在用户打开相关开关、当前剧集缺少可靠区间时才请求数据。`missing` 是 `intro` 和 `credits` 的子集。宿主校验起止时间和请求是否仍属于当前剧集。已有片源标记优先，回调无结果、过期或被取消时保持播放。宿主绘制倒计时并执行跳转。停用或卸载模块会注销提供方，取消进行中的查询。

## AniSkip

在「模块 → 发现」安装 [AniSkip 片头片尾](../modules/aniskip.arohaplugin)，再到播放器「更多」开启自动跳过片头或片尾。脚本按用户指定的季映射、媒体库本季 MAL 编号、单集元数据的 MAL 编号依次匹配。缺少可信编号、季号或集号时跳过查询。

在「模块 → 已安装」打开 AniSkip 的配置，按 `媒体库系列名#季号=MAL编号` 补充映射，如 `进击的巨人#1=16498`，多条用分号分隔。更改后下次加载剧集生效。模块沿用 `aroha.aniskip` 和配置键 `mappings`，可继续读取旧版保存的映射。

请求只发送 MAL 编号、集号、缺少的类型和固定参数 `episodeLength=0`。本地逐段排除时长偏差超过 2 秒、越界或超过 240 秒的区间。相同时长也有可能对应不同剪辑，用户仍能取消跳转。

在仓库根目录执行 `node Examples/check-markers.mjs` 可用模拟网络响应检查同一个发布脚本。该检查覆盖缺少编号、跨季、手动覆盖、请求类型、时长和非法区间。实际设备仍需各自的 JavaScript 宿主和播放器集成。

## 画面滤镜

在 `manifest.json` 中声明 `"apiVersion": 1` 和 `"requires": ["video.filters"]`。脚本启动时，每种滤镜调用一次 `aroha.filters.add({ id, title, note, shader })`，每个模块最多注册 12 种滤镜。

- `id` 在模块内唯一，匹配 `^[a-z][a-z0-9_-]{0,39}$`，更新时保持不变。
- `title` 是非空名称，最多 24 个字符。`note` 可省略，最多 200 个字符。
- `shader` 传入最多 64 KiB 的 mpv GLSL 源码，定义 `vec4 hook()`。仅支持单次处理，依次声明 `//!HOOK MAIN` 和 `//!BIND HOOKED`。可加 `//!DESC` 说明，不支持其他指令或 `#include`。

```js
aroha.filters.add({
  id: "muted",
  title: "淡彩",
  note: "保留六成色彩饱和度",
  shader: `//!HOOK MAIN
//!BIND HOOKED

vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    float y = dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
    return vec4(mix(vec3(y), c.rgb, 0.6), c.a);
}
`
});
```

启用「Aroha 超分与补帧」后，播放时在「画面 → 滤镜」选择效果，可用原画对比。停用或卸载脚本时，播放器会撤销它注册的滤镜。完整示例见[动漫滤镜](../modules/filters.arohaplugin)中的赛璐璐和油画。
