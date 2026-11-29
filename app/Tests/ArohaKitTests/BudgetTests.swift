import XCTest
@testable import ArohaKit

/// The budget model must reproduce the calibration table in docs/surveys/m-series-performance.md §5.
final class BudgetTests: XCTestCase {
    let m = BudgetModel(C: 1.0, theta: 0.82)
    let bd = BudgetModel.Source(width: 1920, height: 1080, fps: 23.976)

    func testCalibrationRows() {
        XCTAssertEqual(m.utilization(Recipes.named("m5")!, bd, rife: false), 0.37, accuracy: 0.01)
        XCTAssertEqual(m.utilization(Recipes.named("m5")!, bd, rife: true), 0.91, accuracy: 0.01)
        XCTAssertEqual(m.utilization(Recipes.named("restore-l")!, bd, rife: true), 1.18, accuracy: 0.01)
        XCTAssertEqual(m.utilization(Recipes.named("restore-vl")!, bd, rife: false), 0.67, accuracy: 0.01)
    }

    func testAdvisorStepsDownKeepingRife() {
        let a = HeadroomAdvisor.advise(model: m, recipe: Recipes.named("restore-l")!, source: bd, rife: true, recentDelayed: 0)
        XCTAssertEqual(a.level, .over)
        XCTAssertEqual(a.suggestRecipe, "m5")
    }

    func test4KDisablesAnime4K() {
        let k = BudgetModel.Source(width: 3840, height: 2160, fps: 23.976)
        XCTAssertEqual(m.shaderCost(Recipes.named("m5")!, k), Recipes.baseCost)
    }
}
