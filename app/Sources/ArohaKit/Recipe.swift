import Foundation

/// A playback quality preset. `cost` is the full-clock GPU ms / frame measured on the calibration
/// machine (Air 13 M5, 8-core GPU, 1080p BD → 2940×1654), see docs/surveys/m-series-performance.md §2.
public struct Recipe: Codable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let shaders: [String]        // relative to the shader directory
    public let cost: Double             // full-clock ms / output frame (1080p source)
    public let note: String

    public var usesAnime4K: Bool { !shaders.isEmpty }   // any CNN shader (Anime4K / ArtCNN) — off for 4K
}

public enum Recipes {
    static let a = "Anime4K/Anime4K_"

    /// Options shared by every preset: scaler base + light deband (M5 baseline, Tigerest-measured).
    public static let baseOptions: [(String, String)] = [
        ("scale", "ewa_lanczos"), ("cscale", "ewa_lanczos"), ("dscale", "mitchell"),
        ("scale-antiring", "0.8"), ("cscale-antiring", "0.8"),
        ("sigmoid-upscaling", "yes"), ("correct-downscaling", "yes"),
        ("deband", "yes"), ("deband-iterations", "1"), ("deband-threshold", "24"),
        ("deband-range", "12"), ("deband-grain", "6"), ("dither-depth", "auto"),
    ]

    /// Cost of the scaler base alone (ewa_lanczos at 2940×1654). Scales with output pixels, not source.
    public static let baseCost = 3.6

    /// Ordered from cheapest to most expensive (the headroom advisor steps along this order).
    public static let all: [Recipe] = [
        Recipe(id: "base", label: "底座", shaders: [], cost: baseCost,
               note: "ewa_lanczos + 轻去色带，无 CNN"),
        Recipe(id: "restore-s", label: "Restore S", shaders: [a + "Clamp_Highlights.glsl", a + "Restore_CNN_Soft_S.glsl", a + "Upscale_CNN_x2_S.glsl"],
               cost: 8.0, note: "老片 / SD：偏柔，避免过锐（成本为估算）"),
        Recipe(id: "m5", label: "M5 链", shaders: [a + "Clamp_Highlights.glsl", a + "Restore_CNN_M.glsl", a + "Upscale_CNN_x2_M.glsl"],
               cost: 12.6, note: "网络源 1080p：Clamp + Restore M + Upscale M"),
        Recipe(id: "artcnn", label: "ArtCNN", shaders: ["ArtCNN/ArtCNN_C4F16.glsl"],
               cost: 18.0, note: "BD 高码率 1080p：干净放大，不做修复（成本为估算）"),
        Recipe(id: "restore-l", label: "Restore L", shaders: [a + "Clamp_Highlights.glsl", a + "Restore_CNN_L.glsl", a + "Upscale_CNN_x2_M.glsl"],
               cost: 17.2, note: "720p 及以下：修复收益高"),
        Recipe(id: "restore-vl", label: "Restore VL", shaders: [a + "Clamp_Highlights.glsl", a + "Restore_CNN_VL.glsl"],
               cost: 22.8, note: "Clamp + Restore VL；仅适合不补帧"),
    ]

    public static let defaultID = "auto"   // "auto" = SourceClassifier + budget gate
    public static func named(_ id: String) -> Recipe? { all.first { $0.id == id } }
}

/// Picks a recipe from what the source is. Thresholds are deliberately simple and live in one place.
public enum SourceClassifier {
    public struct Input: Sendable {
        public var width: Int, height: Int, fps: Double
        public var codec: String          // mpv codec name: h264 / hevc / av1 / …
        public var bitrateKbps: Double?   // nil = unknown
        public var hdr: Bool
        public init(width: Int, height: Int, fps: Double, codec: String, bitrateKbps: Double?, hdr: Bool) {
            self.width = width; self.height = height; self.fps = fps; self.codec = codec; self.bitrateKbps = bitrateKbps; self.hdr = hdr
        }
    }
    public struct Result: Sendable, Equatable { public var category: String; public var preferred: String }

    public static func classify(_ i: Input) -> Result {
        if i.width >= 3200 || i.height >= 2000 || i.hdr { return .init(category: i.hdr ? "HDR" : "4K", preferred: "base") }
        let aspect = i.height > 0 ? Double(i.width) / Double(i.height) : 1.78
        if i.height <= 576 || abs(aspect - 4.0 / 3.0) < 0.08 { return .init(category: "老片 / SD", preferred: "restore-s") }
        if i.height <= 800 { return .init(category: "\(i.height)p", preferred: "restore-l") }
        let efficient = ["hevc", "h265", "av1", "vp9"].contains { i.codec.lowercased().contains($0) }
        let threshold = efficient ? 5000.0 : 8000.0
        if let b = i.bitrateKbps, b >= threshold { return .init(category: "1080p 高码率", preferred: "artcnn") }
        return .init(category: i.bitrateKbps == nil ? "1080p" : "1080p 网络源", preferred: "m5")
    }

    /// Category default, then step down (cheaper recipes) until the prediction fits `maxU`.
    public static func pick(_ i: Input, model: BudgetModel, interp: Bool, maxU: Double = 0.85) -> (recipe: Recipe, label: String) {
        let c = classify(i)
        let src = BudgetModel.Source(width: i.width, height: i.height, fps: i.fps)
        let pref = Recipes.named(c.preferred) ?? Recipes.named("m5")!
        if model.utilization(pref, src, rife: interp) <= maxU { return (pref, "\(c.category) → \(pref.label)") }
        let cheaper = Recipes.all.filter { $0.cost < pref.cost }.sorted { $0.cost > $1.cost }
        let fit = cheaper.first { model.utilization($0, src, rife: interp) <= maxU } ?? Recipes.named("base")!
        return (fit, "\(c.category) → \(fit.label)（\(pref.label) 超预算\(interp ? "，因补帧 2×" : "")）")
    }
}
