// `swift run aroha-selftest` — plain assertions (this machine has only Command Line Tools: no XCTest,
// no swift-testing macro plugin). Checks the budget model against docs/surveys/m-series-performance.md §5.
import Foundation
import ArohaKit

var failures = 0
func check(_ c: Bool, _ msg: String) { print(c ? "✓" : "✗", msg); if !c { failures += 1 } }
func near(_ a: Double, _ b: Double, _ tol: Double = 0.01) -> Bool { abs(a - b) < tol }

let m = BudgetModel(C: 1.0, theta: 0.82)
let bd = BudgetModel.Source(width: 1920, height: 1080, fps: 23.976)
let u = { (id: String, rife: Bool) in m.utilization(Recipes.named(id)!, bd, rife: rife) }

check(near(u("m5", false), 0.37), "M5 链不补帧 37%（实测 0 延迟帧）")
check(near(u("m5", true), 0.91), "M5 链 + RIFE 91%（短测 0 延迟、长播边缘）")
check(near(u("restore-l", true), 1.18), "Restore L 链 + RIFE 118%（实测 17–31 延迟帧）")
check(near(u("restore-vl", false), 0.67), "Restore VL 不补帧 67%（实测 0 延迟帧）")

let a = HeadroomAdvisor.advise(model: m, recipe: Recipes.named("restore-l")!, source: bd, rife: true, recentDelayed: 0)
check(a.level == .over && a.suggestRecipe == "m5", "超预算时降一档到 M5 链并保留补帧（\(a.message)）")
let up = HeadroomAdvisor.advise(model: m, recipe: Recipes.named("base")!, source: bd, rife: false, recentDelayed: 0)
check(up.level == .roomy && up.suggestRecipe == "restore-vl", "余量充足时推荐 ≤70% 的最高档（\(up.message)）")
let k4 = BudgetModel.Source(width: 3840, height: 2160, fps: 23.976)
check(m.shaderCost(Recipes.named("m5")!, k4) == Recipes.baseCost, "≥ 4K 片源关闭 Anime4K")
let bebop = BudgetModel.Source(width: 1448, height: 1080, fps: 23.976)
check(m.utilization(Recipes.named("m5")!, bebop, rife: false) < u("m5", false), "4:3 老片按像素比例打折")

print(failures == 0 ? "全部通过" : "\(failures) 项失败")
exit(failures == 0 ? 0 : 1)
