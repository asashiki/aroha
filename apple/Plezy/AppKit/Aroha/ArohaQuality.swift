#if os(macOS)
import Foundation

/// Aroha's quality chain: shader recipes and the pure, transparent source classifier lookup table.
/// Costs are full-clock GPU ms per output frame measured on the calibration Mac (Air 13 M5, 8-core GPU, 1080p → 2940×1654).
struct ArohaRecipe: Equatable, Sendable {
    let id: String
    let label: String
    /// Files under the app's bundled `shaders` folder, in order.
    let shaders: [String]
    let cost: Double
    let note: String
}

enum ArohaRecipes {
    private static let a = "anime4k/Anime4K_"

    static let baseCost = 3.6

    // No Anime4K_Clamp_Highlights: under vo_avfoundation its STATSMAX lands misaligned with the PREKERNEL pass, and the
    // clamp then subtracts a dark neighbour's luma from bright skin in linear light (blue hits 0: yellow patches at edges).
    static let all: [ArohaRecipe] = [
        ArohaRecipe(id: "base", label: "原画", shaders: [], cost: baseCost, note: "不加载超分与修复滤镜"),
        ArohaRecipe(id: "restore-s", label: "老片柔化", shaders: [a + "Restore_CNN_Soft_S.glsl", a + "Upscale_CNN_x2_S.glsl"],
                    cost: 7.0, note: "480p / 老番去噪柔化"),
        ArohaRecipe(id: "m5", label: "动漫修复", shaders: [a + "Restore_CNN_M.glsl", a + "Upscale_CNN_x2_M.glsl"],
                    cost: 12.6, note: "720p / 1080p 去压缩与拉线"),
        ArohaRecipe(id: "artcnn", label: "纯净放大", shaders: ["artcnn/ArtCNN_C4F16.glsl"],
                    cost: 13.8, note: "高码率蓝光锐利放大不改色"),
    ]

    static func named(_ id: String) -> ArohaRecipe? {
        if let exact = all.first(where: { $0.id == id }) { return exact }
        // Migrate legacy low-res tiers cleanly to 动漫修复.
        if id == "restore-l" || id == "restore-vl" {
            return all.first { $0.id == "m5" }
        }
        return nil
    }
}

/// A look applied after the clarity recipe: one shader, chosen on its own. `style` filters repaint the picture and only
/// show while the 更多滤镜 module is on.
struct ArohaFilter: Equatable, Sendable {
    let id: String
    let label: String
    let note: String
    /// File under the bundled `shaders` folder; nil for none.
    let shader: String?
    let style: Bool
}

enum ArohaFilters {
    private static let f = "aroha-filters/Aroha_"

    static let all: [ArohaFilter] = [
        ArohaFilter(id: "none", label: "默认", note: "不加滤镜", shader: nil, style: false),
        ArohaFilter(id: "vivid", label: "鲜明", note: "轻微对比与自然饱和", shader: f + "Vivid.glsl", style: false),
        ArohaFilter(id: "warm", label: "暖调胶片", note: "偏暖、黑位微抬", shader: f + "Warm.glsl", style: false),
        ArohaFilter(id: "cool", label: "清透冷调", note: "偏冷、通透", shader: f + "Cool.glsl", style: false),
        ArohaFilter(id: "mono", label: "黑白", note: "只留明暗", shader: f + "Mono.glsl", style: false),
        ArohaFilter(id: "oil", label: "油画", note: "笔触化 · 吃 GPU", shader: f + "OilPaint.glsl", style: true),
        ArohaFilter(id: "cel", label: "赛璐璐", note: "色阶分层 + 描边", shader: f + "Cel.glsl", style: true),
    ]

    static func named(_ id: String) -> ArohaFilter? { all.first { $0.id == id } }
}

struct ArohaSource: Equatable, Sendable {
    var width: Int
    var height: Int
    var fps: Double
    var codec: String
    var bitrateKbps: Double?
    var hdr: Bool

    var is4KOrLarger: Bool { width >= 3200 || height >= 2000 }
    var isAbove1080p: Bool { width > 1920 || height > 1080 }
    var pixelRatio: Double { Double(width * height) / (1920.0 * 1080.0) }
}

/// Pure lookup table for `自动`: zero hidden budget overrides.
enum ArohaClassifier {
    struct Result: Equatable, Sendable { var category: String; var preferred: String }

    static func classify(_ s: ArohaSource) -> Result {
        if s.is4KOrLarger || s.hdr { return Result(category: s.hdr ? "HDR 原片" : "4K 原片", preferred: "base") }
        let aspect = s.height > 0 ? Double(s.width) / Double(s.height) : 1.78
        if s.height <= 576 || abs(aspect - 4.0 / 3.0) < 0.08 { return Result(category: "老片 / SD", preferred: "restore-s") }
        if s.height <= 800 { return Result(category: "\(s.height)p", preferred: "m5") }
        let efficient = ["hevc", "h265", "av1", "vp9"].contains { s.codec.lowercased().contains($0) }
        if let b = s.bitrateKbps, b >= (efficient ? 5000 : 8000) { return Result(category: "1080p 高码率", preferred: "artcnn") }
        return Result(category: s.bitrateKbps == nil ? "1080p" : "1080p 网络源", preferred: "m5")
    }

    static func pick(_ s: ArohaSource) -> (recipe: ArohaRecipe, reason: String) {
        let c = classify(s)
        let recipe = ArohaRecipes.named(c.preferred) ?? ArohaRecipes.named("m5")!
        return (recipe, c.category)
    }
}

/// Telemetry-only GPU utilization estimate for `ArohaDebugHud` (never overrides the user's or classifier's choice).
struct ArohaBudget: Sendable {
    var C = 1.0
    var theta = 0.82
    var interpCost = 3.0
    var frcInterpCost = 11.5

    static func isLowLatency(source: ArohaSource, outFps: Double?) -> Bool {
        guard let outFps, source.fps > 0, !source.hdr, !source.isAbove1080p else { return false }
        let ratio = outFps / source.fps
        return abs(ratio - 2.0) < 0.02 || abs(ratio - 4.0) < 0.02
    }

    func shaderCost(_ r: ArohaRecipe, _ s: ArohaSource) -> Double {
        if s.is4KOrLarger { return ArohaRecipes.baseCost }
        return ArohaRecipes.baseCost + max(0, r.cost - ArohaRecipes.baseCost) * min(1.0, s.pixelRatio)
    }

    func utilization(_ r: ArohaRecipe, _ s: ArohaSource, outFps: Double?) -> Double {
        let fps = s.fps > 0 ? s.fps : 23.976
        let fout = outFps ?? fps
        let synth = max(0, fout - fps)
        let perSynth = Self.isLowLatency(source: s, outFps: outFps) ? interpCost : frcInterpCost
        return (shaderCost(r, s) * fout + perSynth * synth) / (1000 * C * theta)
    }
}
#endif
