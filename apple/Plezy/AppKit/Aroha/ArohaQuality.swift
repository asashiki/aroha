#if os(macOS)
import Foundation

/// Aroha's quality chain (ported from Aroha `main`, ArohaKit/Recipe.swift and Budget.swift): shader recipes, the source
/// classifier that picks one, and the GPU budget model that steps it down when frame interpolation needs the headroom.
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

    /// Cheapest first: the budget gate steps down along this order.
    static let all: [ArohaRecipe] = [
        ArohaRecipe(id: "base", label: "原画", shaders: [], cost: baseCost, note: "不加着色器"),
        ArohaRecipe(id: "restore-s", label: "柔和修复", shaders: [a + "Clamp_Highlights.glsl", a + "Restore_CNN_Soft_S.glsl", a + "Upscale_CNN_x2_S.glsl"],
                    cost: 7.0, note: "老片、SD：偏柔，避免过锐"),
        ArohaRecipe(id: "m5", label: "标准增强", shaders: [a + "Clamp_Highlights.glsl", a + "Restore_CNN_M.glsl", a + "Upscale_CNN_x2_M.glsl"],
                    cost: 12.6, note: "网络源 1080p"),
        ArohaRecipe(id: "artcnn", label: "干净放大", shaders: ["artcnn/ArtCNN_C4F16.glsl"],
                    cost: 13.8, note: "BD 高码率 1080p：只放大不修复"),
        ArohaRecipe(id: "restore-l", label: "强力修复", shaders: [a + "Clamp_Highlights.glsl", a + "Restore_CNN_L.glsl", a + "Upscale_CNN_x2_M.glsl"],
                    cost: 17.2, note: "720p 及以下"),
        ArohaRecipe(id: "restore-vl", label: "极致修复", shaders: [a + "Clamp_Highlights.glsl", a + "Restore_CNN_VL.glsl"],
                    cost: 22.8, note: "最重；不建议同时补帧"),
    ]

    static func named(_ id: String) -> ArohaRecipe? { all.first { $0.id == id } }
}

struct ArohaSource: Equatable, Sendable {
    var width: Int
    var height: Int
    var fps: Double
    var codec: String
    var bitrateKbps: Double?
    var hdr: Bool

    var is4KOrLarger: Bool { width >= 3200 || height >= 2000 }
    var pixelRatio: Double { Double(width * height) / (1920.0 * 1080.0) }
}

enum ArohaClassifier {
    struct Result: Equatable, Sendable { var category: String; var preferred: String }

    static func classify(_ s: ArohaSource) -> Result {
        if s.is4KOrLarger || s.hdr { return Result(category: s.hdr ? "HDR" : "4K", preferred: "base") }
        let aspect = s.height > 0 ? Double(s.width) / Double(s.height) : 1.78
        if s.height <= 576 || abs(aspect - 4.0 / 3.0) < 0.08 { return Result(category: "老片 / SD", preferred: "restore-s") }
        if s.height <= 800 { return Result(category: "\(s.height)p", preferred: "restore-l") }
        let efficient = ["hevc", "h265", "av1", "vp9"].contains { s.codec.lowercased().contains($0) }
        if let b = s.bitrateKbps, b >= (efficient ? 5000 : 8000) { return Result(category: "1080p 高码率", preferred: "artcnn") }
        return Result(category: s.bitrateKbps == nil ? "1080p" : "1080p 网络源", preferred: "m5")
    }

    /// The category's recipe, stepped down until the predicted GPU load fits `maxU`.
    static func pick(_ s: ArohaSource, budget: ArohaBudget, outFps: Double?, maxU: Double = 0.85) -> (recipe: ArohaRecipe, reason: String) {
        let c = classify(s)
        let preferred = ArohaRecipes.named(c.preferred) ?? ArohaRecipes.named("m5")!
        if budget.utilization(preferred, s, outFps: outFps) <= maxU { return (preferred, c.category) }
        let cheaper = ArohaRecipes.all.filter { $0.cost < preferred.cost }.sorted { $0.cost > $1.cost }
        let fit = cheaper.first { budget.utilization($0, s, outFps: outFps) <= maxU } ?? ArohaRecipes.named("base")!
        return (fit, "\(c.category)，\(preferred.label)超预算" + (outFps != nil ? "（因补帧）" : ""))
    }
}

/// U = (S·f_out + R·f_synth) / (1000·C·θ); docs/surveys/m-series-performance.md §5 on Aroha `main`.
struct ArohaBudget: Sendable {
    /// GPU power relative to the calibration Mac.
    var C = 1.0
    /// Sustained-performance factor (fanless Air ≈ 0.82).
    var theta = 0.82
    /// VideoToolbox interpolation's GPU share per synthesized frame (estimate).
    var interpCost = 3.0

    func shaderCost(_ r: ArohaRecipe, _ s: ArohaSource) -> Double {
        if s.is4KOrLarger { return ArohaRecipes.baseCost }
        return ArohaRecipes.baseCost + max(0, r.cost - ArohaRecipes.baseCost) * min(1.0, s.pixelRatio)
    }

    func utilization(_ r: ArohaRecipe, _ s: ArohaSource, outFps: Double?) -> Double {
        let fps = s.fps > 0 ? s.fps : 23.976
        let fout = outFps ?? fps
        let synth = max(0, fout - fps)
        return (shaderCost(r, s) * fout + interpCost * synth) / (1000 * C * theta)
    }
}
#endif
