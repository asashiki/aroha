import Foundation

/// GPU budget model from docs/surveys/m-series-performance.md §5:
///   U = (S·f_out + R·f_synth) / (1000·C·θ)
/// S: shader chain full-clock ms/frame, R: RIFE full-clock GPU ms per synthesized frame (cpu-ane ≈ 6),
/// C: GPU power relative to the calibration machine, θ: sustained-performance factor (fanless Air ≈ 0.82).
public struct BudgetModel: Codable, Sendable {
    public var C: Double
    public var theta: Double
    public var rifeCost: Double = 6.0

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
        let fout = rife ? fps * 2 : fps
        let synth = rife ? fps : 0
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
    static func level(_ u: Double) -> HeadroomLevel { u <= 0.70 ? .roomy : (u <= 0.90 ? .tight : .over) }

    /// Rules (§6): RIFE first, quality second. Over budget → step quality down keeping RIFE;
    /// lots of headroom → offer the highest preset that still fits ≤ 70 %.
    public static func advise(model: BudgetModel, recipe: Recipe, source: BudgetModel.Source, rife: Bool,
                              recentDelayed: Int) -> HeadroomAdvice {
        let u = model.utilization(recipe, source, rife: rife)
        var lvl = level(u)
        let idx = Recipes.all.firstIndex(of: recipe) ?? 0
        var msg: String
        var suggest: String?
        if source.is4KOrLarger {
            msg = "4K 片源：Anime4K 已自动关闭" + (rife ? "，RIFE 旁路" : "")
        } else if lvl == .over {
            let lower = Recipes.all[..<idx].reversed().first { model.utilization($0, source, rife: rife) <= 0.90 }
            if let l = lower { suggest = l.id; msg = "超出持续预算，建议降到「\(l.label)」并保留补帧" }
            else { msg = rife ? "即使底座也超预算，建议关闭补帧" : "超出持续预算" }
        } else if lvl == .tight {
            msg = "短播可行，长播注意温度与降频"
        } else {
            let higher = Recipes.all[(idx + 1)...].last { model.utilization($0, source, rife: rife) <= 0.70 }
            if let h = higher { suggest = h.id; msg = "余量充足，可升到「\(h.label)」" } else { msg = "余量充足" }
        }
        if recentDelayed > 0 {
            if lvl == .roomy { lvl = .tight }
            msg = "最近 10 秒出现 \(recentDelayed) 个延迟帧；" + msg
        }
        return HeadroomAdvice(predictedU: u, level: lvl, message: msg, suggestRecipe: suggest, C: model.C, theta: model.theta)
    }
}
