# Aroha 画质与 Shader 视觉百科图鉴

MacBook Air M5（16GB / 60Hz / 无风扇）实测 · 2026-11-29 · 每张卡回答三个问题：**它在画面上做了什么**、**M5 要付出多少**、**Aroha 用不用**。

> [!TIP]
> 想亲手对比，打开 [Visual Tinker 划像调参器](ryugi:html/visual-tinker)：7 个测试帧 × 37 种配置，左右拖动 A/B，并显示每个配置的实测 GPU 占用和延迟帧。本文的静态图都是从同一批渲染里截出来的。

## 先读这三条

1. **推荐默认链路不变**：`Clamp_Highlights → Restore_CNN_M → Upscale_CNN_x2_M`，底座 `ewa_lanczos`、抗振铃 0.8、轻度去色带。它在 RIFE 补帧后的 48 fps 压力下仍是 0 延迟帧。
2. **开着 RIFE 就不要往上升档**：Restore L、VL、ArtCNN 在单独播放时都能跑，但和 RIFE 同时开时，在 M5 Air 上会出现延迟帧。「算力余量向上推荐」只能在不开补帧时触发。
3. **RIFE 必须用 **`cpu-ane`（Tigerest 主程序已经这样传参，vpy 里的 cpu-gpu 只是默认值）：Encoder / Refine 交给神经网络引擎后，和 M5 链同时跑时，每帧从 56 ms 降到 36 ms，回到了 24→48 的 41.7 ms 预算以内。

## 怎么读这些数字

- **GPU 占用**：`ioreg` 里的 Device Utilization（和活动监视器同源），在全屏 gpu-next / macvk 窗口实播 8 秒时每 0.25 秒采样一次求平均。片源为孤独摇滚 BD OP，1080p → 2940×1654（1.53×）。
- **「1×」**是正常 23.976 fps 播放；**「48 fps 压力」**用 2× 速度播放，模拟 RIFE 补帧后 shader 要处理的帧数（不含 RIFE 本身的开销）。
- **Apple GPU 会动态调频**：负载低时会降频，让占用率维持在 60–85%，所以 1× 下这个区间里的高低基本是噪声。同一个配置连测两次，得到 62.6% 和 75.1%。逐 Pass 毫秒也一样：M5 链在 1× 时合计 19.7 ms，到 48 fps 反而降到 13.3 ms，因为 GPU 升频了。**真正可靠的信号是「打满 ≥95%」和「延迟帧数」。**
- **边缘锐度**：裁切区域内 Sobel 梯度均值相对 `ewa_lanczos` 的变化，只作为辅助参考。

**链路级 GPU 占用：正常播放 vs RIFE 后 48 fps**

| chain | 1× 实播 | 48 fps 压力 |
| --- | --- | --- |
| ewa_lanczos 底座 (0) | 62.6 | 81.9 |
| Tigerest 默认 (2) | 73.8 | 86.7 |
| M5 基线链 (0) | 74.6 | 82.4 |
| Restore L 链 (0) | 75.2 | 95 |
| Soft L 链 (0) | 74.4 | 95.1 |
| Krig + ArtCNN DS (41) | 84.2 | 99.1 |
| 激进 UL 链 (7) | 97.7 | 99.4 |

## 1. 基础缩放器：画面的「底座」

所有超分 shader 最后都要缩放到屏幕尺寸，没有超分时也是由它把 1080p 拉到 2940 宽。它决定了斜线是否平滑、边缘是否有阶梯。

![bilinear / spline36 / ewa_lanczos](../../.artideck/artifacts/document/shader-encyclopedia/assets/fig_scalers.jpg)

| 缩放器 | 画面上 | 1× GPU | Aroha |
| --- | --- | --- | --- |
| bilinear | 最糊，斜线有阶梯 | 23.9% | 只作参照 |
| spline36 / mitchell | 可分离两遍；mitchell 偏柔 | 42% / 33% | mitchell 用作缩小（dscale） |
| **ewa_lanczos** | 二维圆形取样，斜线最干净 | 62.6%（另一次 75.1%） | **默认放大** |
| ewa_lanczossharp | 稍锐，更容易出亮边 | 68.5% | 可选 |

> [!NOTE]
> **意外发现**：在 M5 Air 上，`ewa_lanczos` 本身就是最贵的内建项。把 1080p 拉到 2940 宽，它单独就让 GPU 从 24% 升到六七成（虽然大部分是降频带来的虚高）。之后叠加 Anime4K 时，相当一部分预算其实花在这个底座上。

## 2. 抗振铃（antiring）

![antiring 0 vs 0.8](../../.artideck/artifacts/document/shader-encyclopedia/assets/fig_antiring.jpg)

抗振铃用来压制锐利缩放器在高反差边缘外侧产生的亮圈。在这批偏软的 Web 源上，0 和 0.8 肉眼几乎看不出区别，代价也一样。**保持 0.6–0.8 属于「无害保险」**，锐利 BD 线稿上的收益需要补测。

## 3. Anime4K Restore：把发糊的线条「描实」

Restore 系列不改变分辨率，而是在原尺寸上修复模糊、压缩块和之前缩放留下的伪影。档位 S / M / L / VL / UL，每升一档网络大约翻倍。Soft 系列以锐度换取更少的亮边和锯齿。

![ewa / Restore M / Restore UL](../../.artideck/artifacts/document/shader-encyclopedia/assets/fig_restore.jpg)

| 档位 | 本帧边缘锐度 | 1× GPU / 延迟帧 | 结论 |
| --- | --- | --- | --- |
| S | — | 75.5% / 0 | 便宜，效果偏弱 |
| **M** | **+24.2%**（芙莉莲）· +10.0%（眼部特写） | 75.5% / 0 | **性价比最高** |
| L | 与 M 接近 | 74.7% / 0 | 单开可以；与 RIFE 同开不行 |
| VL | — | 82.0% / 0 | 只在不开补帧时考虑 |
| UL | +22.4% | **95.0% / 28** | M5 Air 跑不动 |
| GAN UL | — | **95.1% / 26** | M5 Air 跑不动 |

结论：在这批低码率源上，UL 没有比 M 好多少（锐度 +22% 对 +24%），代价却高得多。**M 已经吃到了大部分收益。**

## 4. 三条候选链路

![M5 / Restore L / Soft L](../../.artideck/artifacts/document/shader-encyclopedia/assets/fig_chains.jpg)

| 链路 | 锐度（小路 / 辛美尔） | 48 fps 压力 | + RIFE cpu-ane | 用途 |
| --- | --- | --- | --- | --- |
| **M5 基线** | +17.7% / +18.3% | 82.4%，0 延迟 | **0 延迟**，RIFE 36.1 ms | **默认** |
| Restore L | +15.7% / +14.5% | 95.0%，0 延迟 | 17 延迟，RIFE 53.7 ms | 只在不开补帧时升级 |
| Soft L | +5.6% / +4.4% | 95.1%，0 延迟 | 未测（代价同 L） | 亮边明显的老片 |

> [!WARNING]
> 之前 Tigerest 基线文档里设想的「余量充足时升级到 Restore L」，在**开着 RIFE 时不成立**。Headroom Advisor 必须把「是否在补帧」作为前提条件。

## 5. ArtCNN：更「干净」的动画放大

ArtCNN 是专门为动画训练的亮度 2× 小网络：C4F16 约 1.2 万参数、C4F32 约 4.8 万参数；后缀 DS 表示去噪并锐化，DN 表示去噪并柔化。它**只能在 gpu-next（libplacebo）上运行**，旧版 `vo_gpu` 会报 “LUMA COMPONENTS 4 unsupported” 并拒绝加载；它还依赖 compute shader。

![M5 chain / ArtCNN DS / ArtCNN DN](../../.artideck/artifacts/document/shader-encyclopedia/assets/fig_artcnn.jpg)

| 模型 | 1× | 48 fps 压力 | 结论 |
| --- | --- | --- | --- |
| C4F16 / DS / DN | 81–83%，0 延迟 | **99.6%，44 延迟** | 只能在不开补帧时使用 |
| C4F32 | **95.5%，23 延迟** | — | M5 Air 跑不动（未出图） |

画面上，ArtCNN 保留了原有线宽，不像 Anime4K 那样把线「描黑」；DN 最柔（锐度 −6.5%）。两条路线的取向不同：Anime4K 适合修复发糊的源，ArtCNN 适合本来就干净的源。

## 6. 其他放大器与色度

![ewa vs Krig](../../.artideck/artifacts/document/shader-encyclopedia/assets/fig_krig.jpg)

| Shader | 1× GPU / 延迟 | 结论 |
| --- | --- | --- |
| KrigBilateral（色度） | 74.2% / 0 | 可以和任意亮度链叠加；理论上修正 4:2:0 彩边，本批样本上肉眼差异很小 |
| RAVU Zoom / Lite r3 | 75.6% / 75.1%，0 | 与 ewa_lanczos 接近；依赖 compute |
| FSRCNNX 16 | **88.3% / 5 延迟** | 偏实拍取向，在 M5 上偏贵，不推荐 |
| FSRCNNX 8 LineArt | 76.6% / 0 | 变化很小 |

![Tigerest default vs M5](../../.artideck/artifacts/document/shader-encyclopedia/assets/fig_tigerest.jpg)

## 7. 激进链：反例

![M5 vs aggressive](../../.artideck/artifacts/document/shader-encyclopedia/assets/fig_aggressive.jpg)

Thin HQ 会把线条削细（这一帧边缘锐度 −22.9%，山田凉 −15.5%），1× 播放就要 83 ms、出现 15 个延迟帧。它适合用来「确认 shader 是否真的加载了」，不适合用来看番。

## 8. 去色带（Deband）

![deband off / light / strong](../../.artideck/artifacts/document/shader-encyclopedia/assets/fig_deband.jpg)

如实说明：这批 Web 源的星空和逆光本身色带就不明显，提高对比度后看，关与开也几乎没有差别，可见的变化主要是一层颗粒。**默认保留轻度档**（代价在测量噪声范围内），效果需要用色带严重的 BD 暗场补测。

## 9. RIFE 4.25-lite 补帧（Core ML / Metal）

直接加载 Tigerest 的 `tigerest-rife-vs` 插件与 4.25-lite Core ML 模型（1080p，2×），在 M5 Air 上逐帧计时，剔除预热帧。这套模型只支持 `split-coarse-metal` 管线，其他管线均报 `inference-error`。

**RIFE 每合成一帧的耗时（ms）**

| case | 均值 | p95 |
| --- | --- | --- |
| 单独 · cpu-gpu | 22.73 | 25.05 |
| 单独 · cpu-ane | 18.6 | 19.54 |
| +M5 链 · cpu-gpu | 56.35 | 70.62 |
| +M5 链 · cpu-ane | 36.06 | 50.69 |
| +L 链 · cpu-gpu | 80.12 | 92.34 |
| +L 链 · cpu-ane | 53.67 | 60.25 |

- **单独跑都很宽裕**：cpu-gpu 22.7 ms，cpu-ane 18.6 ms。
- **和 shader 同开时争的是 GPU**：cpu-gpu 被拖到 56 ms（超出预算）。cpu-ane 把 Encoder / Refine 移到神经网络引擎上，只剩运动估计和 warp 在 Metal 上跑，均值 36 ms 回到预算内（p95 偶尔超出）。
- 这次测试中 RIFE 是满速连续推理，比实际播放时按节奏推理更严苛。真实场景的余量会比这里更大。

### 补帧画面：做得好的与翻车的

![RIFE ok](../../.artideck/artifacts/document/shader-encyclopedia/assets/rife_ok.jpg)

![RIFE ghost](../../.artideck/artifacts/document/shader-encyclopedia/assets/rife_ghost_1.jpg)

![ghost zoom](../../.artideck/artifacts/document/shader-encyclopedia/assets/rife_ghost_zoom.jpg)

这一段 40 帧里：画面整体大变的切镜（第 17 帧）被正确识别，直接复用了源帧；一拍二的重复帧（第 11、21、31 帧）原样输出。但**背景不变、只换人物的硬切**（第 25、33 帧）被漏检，生成了「融化」的鬼影帧。对每秒都在切镜的 OP 来说，这类帧肉眼可见。

> [!IMPORTANT]
> 给 Aroha 的建议：在 RIFE 前加一层**局部分块切镜检测**（例如把画面分成 4×4 块，统计变化剧烈的块所占比例），而不是只看全局差异；命中后直接复用最近的源帧。实现成本很低，收益明显。

## 10. 给 Visual Tinker 卡片的一句话版

| 名字 | 一句话 | M5 Air |
| --- | --- | --- |
| Restore M | 把发糊的线条描实，低码率源提升最明显 | ✅ 默认 |
| Restore L / VL | 再强一点；只在不开补帧时用 | ⚠️ 有条件 |
| Restore Soft | 以锐度换取更少的亮边和锯齿 | ⚠️ 有条件 |
| Upscale x2 M | 把修好的画面放大到屏幕尺寸 | ✅ 默认 |
| ArtCNN C4F16 DS / DN | 动画专用的干净放大；DS 更利落，DN 更柔 | ⚠️ 不开补帧时 |
| KrigBilateral | 修正彩色线条边缘的色溢 | ✅ 可叠加 |
| UL / GAN / C4F32 / 激进链 | 好看但吃不下 | ❌ |
| 抗振铃 0.8 · 轻度去色带 | 无害保险 | ✅ 默认 |

## 局限与补测清单

- 片源是 B 站 1080p 公开片段（0.4–2.9 Mbps），属于偏难的 Web 源。BDrip 上 Restore 的收益会更小，而抗振铃、去色带的差异会更明显。等 Emby 重新登录后，用同一套脚本补测。
- 没有采集功耗和温度（`powermetrics` 需要 sudo），也没有做 24 分钟连续热机测试，这部分留给 Demo 阶段的 `aroha doctor`。
- ArtCNN 截图在 macvk 上偶发失败（libplacebo 报 PTS 非单调），所以只拿到了 7 张真实截图；C4F32 没有出图。
- RIFE 是在独立 VapourSynth 进程里测的，没有经过 mpv 的 `vf=vapoursynth` 桥接，因此不含拷贝回读的开销。
