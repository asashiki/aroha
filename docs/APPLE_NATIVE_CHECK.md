# 苹果系统自带能力核对表

> 2026-12-05 · 只读核对本机 SDK 头文件（Command Line Tools，macOS 27.2.1）。**本表还没有做任何性能或画质实测**，「建议」一栏是待验证的方向，不是结论。
> 规矩：以后选任何画面处理技术，先查苹果自带的，再看第三方。

## VideoToolbox 帧处理器（`VTFrameProcessor`）

| 能力 | 接口 | 最低系统 | 输入上限 / 要点 | 对 Aroha 的用处 |
|---|---|---|---|---|
| **补帧 · 画质档** | `VTFrameRateConversion` | macOS 15.4 | 8192×4320；任意插值时间点（`interpolationPhase` 数组），可做 2×、2.5×（24→60）等；有 Normal / Quality 两档 | 补帧预处理首选；实时能否跟上待测 |
| **补帧 · 低延迟档** | `VTLowLatencyFrameInterpolation` | macOS 26 | 均匀插 1、3、7… 帧（2^x−1）；可同时做 2× 放大 | 实时补帧首选候选 |
| 光流 | `VTOpticalFlow` | macOS 15.4 | 输出运动矢量 | 可用于切镜检测、自研插帧，暂不需要 |
| 运动模糊 | `VTMotionBlur` | macOS 15.4 | — | 不适用 |
| **超分 · 画质档** | `VTSuperResolutionScaler` | macOS 26 | 视频输入最大 1920×1080；只有 Normal 一档 | 可与 Anime4K / ArtCNN 对比，作为画质增强候选 |
| **超分 · 低延迟档** | `VTLowLatencySuperResolutionScaler` | macOS 26 | 支持的倍率按分辨率查询 | 实时放大候选 |
| **时域降噪** | `VTTemporalNoiseFilter` | macOS 26 | 用前后多帧参考 | 低码率网络源去噪候选 |

每个处理器都有 `isSupported` / `maximumDimensions`，可以在运行时判断设备支不支持，正好用于「按设备能力自动选」。

## MetalFX

| 能力 | 接口 | 结论 |
|---|---|---|
| 补帧 | `MTLFXFrameInterpolator` | **不适用**：需要游戏渲染提供的深度图和运动矢量，普通视频没有 |
| 放大 | `MTLFXSpatialScaler` / `TemporalScaler` | 为游戏设计；Temporal 同样需要运动矢量。空间放大可作备选，优先级低于 VT 超分 |

## 接入方式（决定工作量）

- **补帧预处理**：解码 → `VTFrameRateConversion` → VideoToolbox 编码，全在 Swift 里完成，不改 mpv。最快能落地。
- **实时补帧 / 实时 VT 超分**：mpv 没有现成滤镜接这些处理器。两条路：①给 mpv 加一个视频滤镜（要自己编译 mpv）；②Aroha 自己解码并处理帧，再交给 mpv 或自己的 Metal 层显示。工作量明显更大，先用实测决定值不值得。

## 下一步（按顺序）

1. 实测 `VTLowLatencyFrameInterpolation` 和 `VTFrameRateConversion`：同一段 1080p 动画，持续 60 秒，记录每帧耗时和温度，截几张插出来的帧给主人看画质（一拍二、切镜处）。
2. 根据结果决定：实时补帧走哪条接入路，还是只做预处理。
3. 把 `VTSuperResolutionScaler` 加进画质对比（与 Anime4K M、ArtCNN C4F16 同帧对比）。

## 还没核对的

- 苹果官方文档里的画质说明、WWDC 讲解（本表只读了头文件）。
- AVFoundation / AVKit 的显示刷新率匹配、HDR/EDR 相关接口——与补帧无关，放到做 HDR 时再查。
