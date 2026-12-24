import Testing
@testable import ArohaPlugins

@Suite struct TogetherWindowsTests {
    private typealias State = TogetherWindows.State

    private let main = State(identifier: "main-AppWindow-1", isVisible: true)
    private let settings = State(identifier: "com_apple_SwiftUI_Settings_window", isVisible: true)
    /// A sheet, a popover, a panel or the file window.
    private let other = State(identifier: nil, isVisible: true)

    @Test func theLastMainWindowLeaves() {
        let closed = State(identifier: "main-AppWindow-2")
        #expect(TogetherWindows.closesLastMain(main, others: [settings, other, closed]))
    }

    @Test func aMainWindowThatIsStillOpenStays() {
        let second = "main-AppWindow-2"
        for open in [State(identifier: second, isVisible: true),
                     State(identifier: second, isMiniaturized: true),
                     State(identifier: second, isTabbed: true)] {
            #expect(!TogetherWindows.closesLastMain(main, others: [open, settings]))
        }
    }

    @Test func closingAnythingElseStays() {
        #expect(!TogetherWindows.closesLastMain(settings, others: [main]))
        #expect(!TogetherWindows.closesLastMain(other, others: [main]))
        // Also while the main window is not on screen, as with the app hidden.
        let hidden = State(identifier: "main-AppWindow-1")
        #expect(!TogetherWindows.closesLastMain(settings, others: [hidden]))
        #expect(!TogetherWindows.closesLastMain(other, others: [hidden]))
    }
}
