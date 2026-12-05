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
check(near(u("m5", true), 0.82), "M5 链 + 系统补帧 82%（实测 60 秒 0 丢帧、4 延迟帧）")
check(near(u("restore-l", true), 1.09), "Restore L 链 + 补帧 109%（超预算）")
check(near(u("restore-vl", false), 0.67), "Restore VL 不补帧 67%（实测 0 延迟帧）")

let a = HeadroomAdvisor.advise(model: m, recipe: Recipes.named("restore-l")!, source: bd, rife: true, recentDelayed: 0)
check(a.level == .over && a.suggestRecipe == "artcnn", "超预算时按成本降一档（ArtCNN 实测 13.8 < Restore L 17.2）并保留补帧（\(a.message)）")
let up = HeadroomAdvisor.advise(model: m, recipe: Recipes.named("base")!, source: bd, rife: false, recentDelayed: 0)
check(up.level == .roomy && up.suggestRecipe == "restore-vl", "余量充足时推荐 ≤70% 的最高档（\(up.message)）")
let k4 = BudgetModel.Source(width: 3840, height: 2160, fps: 23.976)
check(m.shaderCost(Recipes.named("m5")!, k4) == Recipes.baseCost, "≥ 4K 片源关闭 Anime4K")
let bebop = BudgetModel.Source(width: 1448, height: 1080, fps: 23.976)
check(m.utilization(Recipes.named("m5")!, bebop, rife: false) < u("m5", false), "4:3 老片按像素比例打折")

// SourceClassifier: category → recipe, then budget gate at the output frame rate.
func pick(_ w: Int, _ h: Int, _ codec: String, _ kbps: Double?, hdr: Bool = false, interp: Bool = false) -> String {
    SourceClassifier.pick(.init(width: w, height: h, fps: 23.976, codec: codec, bitrateKbps: kbps, hdr: hdr), model: m, interp: interp).recipe.id
}
check(pick(3840, 2160, "hevc", 60000) == "base", "4K Remux → 底座")
check(pick(1920, 1080, "hevc", 15000, hdr: true) == "base", "1080p HDR → 底座")
check(pick(1920, 1080, "h264", 12000) == "artcnn", "BD H.264 12 Mbps → ArtCNN")
check(pick(1920, 1080, "hevc", 5200) == "artcnn", "HEVC 5.2 Mbps 算高码率 → ArtCNN")
check(pick(1920, 1080, "h264", 7900) == "m5", "H.264 7.9 Mbps 低于阈值 → M5")
check(pick(1920, 1080, "h264", 3000) == "m5", "网络源 3 Mbps → M5")
check(pick(1920, 1080, "h264", nil) == "m5", "码率未知 → M5")
check(pick(1280, 720, "h264", 2000) == "restore-l", "720p → Restore L")
check(pick(720, 480, "mpeg2video", 5000) == "restore-s", "SD → Restore S")
check(pick(1440, 1080, "h264", 4000) == "restore-s", "4:3 老片 → Restore S")
check(pick(1920, 1080, "h264", 12000, interp: true) == "m5", "BD + 补帧 48 fps：ArtCNN 超预算自动降到 M5")
check(pick(1280, 720, "h264", 2000, interp: true) == "restore-l", "720p + 补帧：Restore L 按像素打折仍可用")

// per-show memory
let memFile = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-mem-\(UUID().uuidString).json")
let mem = RecipeMemory(file: memFile)
let kA = RecipeMemory.key(server: "s1", seriesId: "100", itemId: "101"), kB = RecipeMemory.key(server: "s1", seriesId: "100", itemId: "102")
mem.remember(kA, recipe: "restore-l")
check(mem.get(kB)?.recipe == "restore-l", "同一部番的另一集沿用手动选的档")
mem.remember(kA, interp: false)
check(RecipeMemory(file: memFile).get(kA) == .init(recipe: "restore-l", interp: false), "记忆落盘后重读一致")
mem.remember(kA, recipe: "auto")
check(mem.get(kA)?.recipe == nil, "选回自动即清除档位记忆")
check(RecipeMemory.key(file: "/a/番/01.mkv") == RecipeMemory.key(file: "/a/番/02.mkv"), "只有集数的文件名按文件夹算同一部")
let sn = RecipeMemory.showName(fromFile:)
check(sn("[Nekomoe] Bocchi the Rock! - 05 [1080p][HEVC].mkv") == "bocchi the rock!", "字幕组命名 → \(sn("[Nekomoe] Bocchi the Rock! - 05 [1080p][HEVC].mkv"))")
check(sn("Frieren.S01E12.1080p.WEB-DL.mkv") == "frieren", "SxxExx 命名 → \(sn("Frieren.S01E12.1080p.WEB-DL.mkv"))")
check(sn("【喵萌】葬送的芙莉莲 第12话 1080p.mp4") == "葬送的芙莉莲", "中文第N话 → \(sn("【喵萌】葬送的芙莉莲 第12话 1080p.mp4"))")
check(sn("bebop_03.mkv") == "bebop", "尾部集数 → \(sn("bebop_03.mkv"))")
check(RecipeMemory.key(file: "/dl/[A] Kon - 01.mkv") != RecipeMemory.key(file: "/dl/[A] Bebop - 01.mkv"), "同一下载文件夹里的不同番分开记")
try? FileManager.default.removeItem(at: memFile)


print(failures == 0 ? "全部通过" : "\(failures) 项失败")
exit(failures == 0 ? 0 : 1)
