import XCTest

/// Goes through the pages as a viewer would, signed in to `Tools/standin-emby.py`, and keeps a picture of each. The first
/// part signs in for the others. Each part starts the app anew and ends at its first fault, so that one fault doesn't hide
/// the pages of the next part. Run by `Tools/walk-phone.sh`.
@MainActor
final class Walk: XCTestCase {
    private static let server = "http://127.0.0.1:8096"
    private var app: XCUIApplication { XCUIApplication() }

    override func setUp() async throws {
        continueAfterFailure = false
        // Otherwise the pictures show another recommendation every time, and the player's controls leave before they are found.
        let app = app
        app.launchArguments = ["-home.feedMoves", "NO", "-player.controlsStay", "120"]
        app.launch()
    }

    func test1Home() {
        // Without a server.
        XCTAssert(app.buttons["添加服务器"].waitForExistence(timeout: 30), "the app doesn't open on the home page")
        picture("01 home without a server")
        tap("全部")
        pause(1)
        picture("02 all pages")
        tap("下载")
        picture("03 downloads, none")
        tap("全部")
        tap("设置")
        pause(1)
        picture("04 settings")
        tap("完成")
        tap("首页")
        tap("添加服务器")
        type(Self.server, into: app.textFields.element(boundBy: 0))
        type("viewer", into: app.textFields.element(boundBy: 1))
        type("password", into: app.secureTextFields.firstMatch)
        picture("05 sign in")
        tap("登录")

        // Home.
        let resume = app.descendants(matching: .any).matching(identifier: "继续观看").firstMatch
        XCTAssert(resume.waitForExistence(timeout: 30), "no home page after signing in")
        declinePassword()
        pause(3)
        picture("06 home")
        drag(from: (0.8, 0.3), to: (0.2, 0.3))
        pause(2)
        picture("07 home, next recommendation")
        app.swipeUp()
        picture("08 home, further down")
        tap("全部")
        pause(1)
        picture("09 all pages, signed in")
        tap("全部")
    }

    func test2Show() {
        tap("媒体库")
        pause(2)
        picture("10 libraries")
        tap("动画")
        pause(2)
        picture("11 library")
        tap("纸灯塔")
        pause(3)
        picture("12 show")
        let cover = button(startingWith: "第 3 集")
        XCTAssert(cover.waitForExistence(timeout: 10), "the episodes don't open at the third")
        cover.swipeLeft()
        pause(1)
        picture("13 show, next episode")
        tap("显示集数")
        pause(1)
        picture("14 show, numbers")
        tap("显示封面")
    }

    func test3Player() throws {
        openShow()
        let play = app.buttons.matching(NSPredicate(format: "label MATCHES %@", ".*(播放|继续)第 \\d+ 集")).firstMatch
        XCTAssert(play.waitForExistence(timeout: 10), "no play button")
        play.tap()
        pause(3)
        picture("16 player")
        tapFilm()
        pause(1)
        picture("17 player, controls gone")
        tapFilm()
        tap("选集")
        pause(1)
        picture("18 player, episodes")
        // A panel takes the place of the controls until the film is touched.
        tapFilm()
        tap("更多")
        pause(1)
        picture("19 player, more")
        tapFilm()
        tap("竖屏")
        pause(2)
        picture("20 player, upright")
        tap("返回")
        pause(3)
        picture("21 show, after playing")
        try checkReports()
    }

    func test4DownloadsAndSearch() {
        openShow()
        let cover = button(startingWith: "第 3 集")
        XCTAssert(cover.waitForExistence(timeout: 10), "the episodes don't open at the third")
        cover.press(forDuration: 1.2)
        pause(1)
        picture("15 menu of an episode")
        tap("下载这一集")
        tap("返回")
        tap("全部")
        tap("下载")
        let done = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '已下载'")).firstMatch
        XCTAssert(done.waitForExistence(timeout: 60), "the download doesn't finish")
        picture("22 downloads")
        tap("搜索")
        type("灯塔", into: app.textFields.firstMatch)
        pause(3)
        picture("23 search")
    }

    /// From the shows being watched, not through the libraries.
    private func openShow() {
        tap("追番")
        let show = button(startingWith: "纸灯塔")
        XCTAssert(show.waitForExistence(timeout: 20), "the show isn't among those being watched")
        show.tap()
        pause(2)
    }

    /// Left of the panel with the settings, and not so far that it could begin a double tap.
    private func tapFilm() { app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.3)).tap() }

    /// The server has to know how far the film was watched.
    private func checkReports() throws {
        struct Report: Decodable { let path: String, position: Double }
        let data = try Data(contentsOf: URL(string: Self.server + "/standin/reports")!)
        let last = try JSONDecoder().decode([Report].self, from: data).last { $0.path.hasSuffix("/Stopped") }
        XCTAssertGreaterThan(last?.position ?? 0, 3, "the server wasn't told where the film was left")
    }

    /// The system offers to keep the password a few seconds after signing in, over everything else.
    private func declinePassword() {
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<10 {
            for label in ["Not Now", "以后"] {
                for button in [app.buttons[label], system.buttons[label]] where button.exists { return button.tap() }
            }
            pause(1)
        }
    }

    /// Straight into the folder: the simulator writes to the Mac's disk, and what is there stays when the walk is broken off.
    private func picture(_ name: String) {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PICTURES"] ?? NSTemporaryDirectory())
        do {
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"))
        } catch {
            XCTFail("the picture \(name) can't be kept: \(error)")
        }
    }

    private func button(_ label: String) -> XCUIElement { app.buttons[label].firstMatch }
    private func button(startingWith label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }

    private func tap(_ label: String) {
        let found = button(label)
        guard found.waitForExistence(timeout: 10) else {
            picture("missing \(label)")
            return XCTFail("no button \(label)")
        }
        print("TAP \(label): \(found.frame), one of \(app.buttons.matching(identifier: label).count)")
        found.tap()
    }

    private func type(_ text: String, into field: XCUIElement) {
        guard field.waitForExistence(timeout: 10) else { return XCTFail("no field for \(text)") }
        field.tap()
        field.typeText(text)
    }

    private func drag(from start: (Double, Double), to end: (Double, Double)) {
        app.coordinate(withNormalizedOffset: CGVector(dx: start.0, dy: start.1))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: end.0, dy: end.1)))
    }

    private func pause(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
}
