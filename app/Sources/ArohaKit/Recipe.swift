import Foundation

/// A playback quality preset. `cost` is the full-clock GPU ms / frame measured on the calibration
/// machine (Air 13 M5, 8-core GPU, 1080p BD → 2940×1654), see docs/surveys/m-series-performance.md §2.
public struct Recipe: Codable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let shaders: [String]        // relative to the shader directory
    public let cost: Double             // full-clock ms / output frame (1080p source)
    public let note: String

    public var usesAnime4K: Bool { shaders.contains { $0.hasPrefix("Anime4K/") } }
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

    public static let all: [Recipe] = [
        Recipe(id: "base", label: "底座", shaders: [], cost: baseCost,
               note: "ewa_lanczos + 轻去色带，无 Anime4K"),
        Recipe(id: "m5", label: "M5 链", shaders: [a + "Clamp_Highlights.glsl", a + "Restore_CNN_M.glsl", a + "Upscale_CNN_x2_M.glsl"],
               cost: 12.6, note: "默认：Clamp + Restore M + Upscale M"),
        Recipe(id: "restore-l", label: "Restore L", shaders: [a + "Clamp_Highlights.glsl", a + "Restore_CNN_L.glsl", a + "Upscale_CNN_x2_M.glsl"],
               cost: 17.2, note: "Clamp + Restore L + Upscale M；本机开补帧会超预算"),
        Recipe(id: "restore-vl", label: "Restore VL", shaders: [a + "Clamp_Highlights.glsl", a + "Restore_CNN_VL.glsl"],
               cost: 22.8, note: "Clamp + Restore VL；仅适合不补帧"),
    ]

    public static let defaultID = "m5"
    public static func named(_ id: String) -> Recipe? { all.first { $0.id == id } }
}
