import Foundation

/// GPU budget model from docs/surveys/m-series-performance.md §5:
///   U = (S·f_out + R·f_synth) / (1000·C·θ)
/// S: shader chain full-clock ms/frame, R: RIFE full-clock GPU ms per synthesized frame (cpu-ane ≈ 6),
/// C: GPU power relative to the calibration machine, θ: sustained-performance factor (fanless Air ≈ 0.82).
public struct BudgetModel: Codable, Sendable {
    public var C: Double
    public var theta: Double
    /// Output / source frame-rate ratio when interpolating (display refresh ÷ source fps, e.g. 60/24 = 2.5).
    public var interpFactor: Double = 2.0
    public var rifeCost: Double = 3.0   // VideoToolbox 2x interpolation, GPU share per synthesized frame (estimate)

    public init(C: Double = 1.0, theta: Double = 0.82) { self.C = C; self.theta = theta }

    public struct Source: Codable, Sendable {
        public var width: Int, height: Int, fps: Double
        public init(width: Int, height: Int, fps: Double) { self.width = width; self.height = height; self.fps = fps }
        public var is4KOrLarger: Bool { width >= 3200 || height >= 2000 }
        /// Anime4K runs at source resolution → its cost scales with source pixels relative to 1080p.
        public var pixelRatio: Double { Double(width * height) / (1920.0 * 1080.0) }
    }

    /// Effective shader cost for this source (4K disables Anime4K; 4:3 / smaller sources are cheaper).
    public func shaderCost(_ r: Recipe, _ s: Source) -> Double {
        if s.is4KOrLarger { return Recipes.baseCost }
        return Recipes.baseCost + max(0, r.cost - Recipes.baseCost) * min(1.0, s.pixelRatio)
    }

    public func utilization(_ r: Recipe, _ s: Source, rife: Bool) -> Double {
        let fps = s.fps > 0 ? s.fps : 23.976
        let factor = max(1, interpFactor)
        let fout = rife ? fps * factor : fps
        let synth = rife ? fps * (factor - 1) : 0
        return (shaderCost(r, s) * fout + rifeCost * synth) / (1000 * C * theta)
    }
}

public enum HeadroomLevel: String, Codable, Sendable { case roomy = "宽裕", tight = "偏紧", over = "超预算", unknown = "未知" }

public struct HeadroomAdvice: Codable, Sendable {
    public var predictedU: Double          // 0…n (1.0 = 100 %)
    public var level: HeadroomLevel
    public var message: String
    public var suggestRecipe: String?      // recipe id to switch to, if any
    public var C: Double
    public var theta: Double
}

public enum HeadroomAdvisor {
    /// Bands from §5 (≤70 % roomy, 70–90 % tight, >90 % drops). The tight band's upper edge is 92 % because the
    /// calibration row "M5 chain + RIFE = 91 %" ran with 0 delayed frames in short tests (edge, but usable);
    /// Restore L + RIFE at 118 % is the first row that measurably dropped frames.
    public static let roomyMax = 0.70, tightMax = 0.92
    static func level(_ u: Double) -> HeadroomLevel { u <= roomyMax ? .roomy : (u <= tightMax ? .tight : .over) }

    /// Rules (§6): RIFE first, quality second. Over budget → step quality down keeping RIFE;
    /// lots of headroom → offer the highest preset that still fits ≤ 70 %.
    public static func advise(model: BudgetModel, recipe: Recipe, source: BudgetModel.Source, rife: Bool,
                              recentDelayed: Int, measuredFullClock: Double? = nil, measuredSeconds: Int = 0) -> HeadroomAdvice {
        let u = model.utilization(recipe, source, rife: rife)
        var lvl = level(u)
        // Measurement beats prediction: the model was calibrated under display-resample (which re-renders every
        // vsync); once ≥ 10 s of real playback shows no late frames and modest GPU use, don't advise stepping down.
        if lvl == .over, recentDelayed == 0, measuredSeconds >= 10, let m = measuredFullClock, m < roomyMax {
            return HeadroomAdvice(predictedU: u, level: .tight,
                                  message: String(format: "模型预测 %.0f%%，但实测 GPU %.0f%%、0 延迟帧：当前配置可用，长播注意温度", u * 100, m * 100),
                                  suggestRecipe: nil, C: model.C, theta: model.theta)
        }
        let idx = Recipes.all.firstIndex(of: recipe) ?? 0
        var msg: String
        var suggest: String?
        if source.is4KOrLarger {
            msg = "4K 片源：Anime4K 已自动关闭" + (rife ? "，补帧旁路" : "")
        } else if lvl == .over {
            let lower = Recipes.all[..<idx].reversed().first { model.utilization($0, source, rife: rife) <= tightMax }
            if let l = lower { suggest = l.id; msg = "超出持续预算，建议降到「\(l.label)」并保留补帧" }
            else { msg = rife ? "即使底座也超预算，建议关闭补帧" : "超出持续预算" }
        } else if lvl == .tight {
            msg = "短播可行，长播注意温度与降频"
        } else {
            let higher = Recipes.all[(idx + 1)...].last { model.utilization($0, source, rife: rife) <= roomyMax }
            if let h = higher { suggest = h.id; msg = "余量充足，可升到「\(h.label)」" } else { msg = "余量充足" }
        }
        if recentDelayed > 0 {
            if lvl == .roomy {
                // The model says it fits, yet frames are late: blame what the model can't see.
                lvl = .tight; suggest = nil
                msg = "最近 10 秒出现 \(recentDelayed) 个延迟帧，但按模型 GPU 余量充足：多半是后台程序抢占 CPU / GPU 或降频"
            } else {
                msg = "最近 10 秒出现 \(recentDelayed) 个延迟帧；" + msg
            }
        }
        return HeadroomAdvice(predictedU: u, level: lvl, message: msg, suggestRecipe: suggest, C: model.C, theta: model.theta)
    }
}
