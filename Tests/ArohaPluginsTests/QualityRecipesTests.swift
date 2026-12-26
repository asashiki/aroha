import Testing
@testable import ArohaPlugins

@Suite struct QualityRecipesTests {
    #if DEBUG
    @Test func selfCheckPasses() {
        let failures = QualitySelfCheck.run()
        #expect(failures.isEmpty, "QualitySelfCheck failures: \(failures.joined(separator: ", "))")
    }
    #endif
}
