import ArohaCore
import XCTest

/// Goes through the pages as a viewer would, signed in to `Tools/standin-emby.py`, and keeps a picture of each. The first
/// part signs in for the others. Each part starts the app anew and ends at its first fault, so that one fault doesn't hide
/// the pages of the next part. Those with a name that ends in "Alone" and `testQuitting` are run by themselves, and
/// those with "Wide" on an iPad. Run by `Tools/walk-phone.sh`.
@MainActor
final class Walk: XCTestCase {
    private static let server = "http://127.0.0.1:8096"
    private var app: XCUIApplication { XCUIApplication() }

    override func setUp() async throws {
        continueAfterFailure = false
        launch()
    }

    /// Otherwise the pictures show another recommendation every time, and the player's controls leave before they are found.
    private func launch(_ more: [String] = []) {
        let app = app
        app.launchArguments = ["-home.feedMoves", "NO", "-player.controlsStay", "120"] + more
        app.launch()
    }

    func test1Home() {
        // Without a server.
        XCTAssert(app.buttons["添加服务器"].waitForExistence(timeout: 30), "the app doesn't open on the home page")
        picture("01 home without a server")
        tap("模块")
        pause(1)
        picture("02 modules, pages")
        tap("展开")
        pause(1)
        picture("03 modules, everything")
        tap("设置")
        pause(1)
        picture("04 settings")
        signIn()
        pause(3)
        picture("06 home")
        drag(from: (0.8, 0.3), to: (0.2, 0.3))
        pause(2)
        picture("07 home, next recommendation")
        drag(from: (0.5, 0.3), to: (0.5, 0.75))
        pause(1)
        picture("08 home, the picture alone")
        drag(from: (0.5, 0.75), to: (0.5, 0.3))
        pause(1)
        tap("编辑首页")
        XCTAssert(app.buttons["收起"].waitForExistence(timeout: 20), "the options of the home page don't open")
        pause(1)
        picture("09 home, editing")
        tap("收起")
        pause(1)
        app.swipeUp()
        pause(1)
        picture("10 home, further down")
        // With every page in the bar, what is installed comes first.
        launch(["-shell.bar", "(home, libraries, settings)"])
        tap("模块")
        pause(1)
        picture("10a modules, every page in the bar")
        XCTAssert(app.switches["弹幕"].firstMatch.isHittable, "without pages the modules aren't shown")
    }

    func test2Show() {
        tap("媒体库")
        pause(2)
        picture("11 libraries")
        tap("动画")
        pause(2)
        picture("12 library")
        tap("纸灯塔")
        pause(3)
        picture("13 show")
        let cover = button(startingWith: "第 3 集")
        XCTAssert(cover.waitForExistence(timeout: 10), "the episodes don't open at the third")
        cover.swipeLeft()
        pause(1)
        picture("14 show, next episode")
        tap("显示集数")
        pause(1)
        picture("15 show, numbers")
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
        tap("更多")
        pause(1)
        picture("18 player, more")
        button(startingWith: "字幕和音轨").tap()
        pause(1)
        picture("19 player, tracks")
        tap("关闭")
        tap("模块")
        pause(1)
        picture("20 player, modules")
        tap("弹幕")
        app.switches["开启"].firstMatch.tap()
        pause(1)
        picture("21 player, options of a module")
        findDanmaku()
        tap("返回模块")
        // Held and dragged to the lower left, where it stays as a button of its own.
        button(startingWith: "弹幕").coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.84)), withVelocity: .slow, thenHoldForDuration: 0.5)
        pause(1)
        picture("21c player, a module put on the film")
        XCTAssert(app.buttons.matching(identifier: "弹幕").allElementsBoundByIndex.contains { $0.frame.midX < app.frame.width / 3 },
                  "the module didn't land at the lower left")
        tap("关闭")
        // Held, it turns into a dial, which only the film shows.
        let speed = app.buttons["倍速"].firstMatch, middle = speed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.8, thenDragTo: middle.withOffset(CGVector(dx: 50, dy: 0)), withVelocity: .slow, thenHoldForDuration: 1)
        XCTAssertNotEqual(speed.value as? String, "1", "the speed doesn't follow the finger")
        tap("倍速")
        pause(1)
        picture("22 player, speeds")
        tapFilm()
        pause(1)
        pauseFilm()
        tap("返回")
        pause(3)
        picture("23 show, after playing")
        try checkReports()
    }

    /// Danmaku of a real work over the made-up film. They come from the internet, so that none found is no fault.
    private func findDanmaku() {
        button(startingWith: "搜索弹幕").tap()
        let field = app.textFields.firstMatch
        type(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "葬送的芙莉莲\n", into: field)
        let work = button(startingWith: "葬送的芙莉莲")
        // Longer than the request may take, so that the picture shows an answer or what went wrong.
        let isFound = work.waitForExistence(timeout: 45)
        picture("21a player, searching danmaku")
        guard isFound else { print("DANMAKU none found"); return tap("返回弹幕") }
        work.tap()
        let episode = button(startingWith: "第1话")
        guard episode.waitForExistence(timeout: 5) else { print("DANMAKU no first episode"); return tap("返回弹幕") }
        episode.tap()
        pause(8)
        picture("21b player, danmaku")
    }

    func testPlayerAlone() throws {
        signIn()
        try test3Player()
    }

    func test4DownloadsAndSearch() {
        openShow()
        let cover = button(startingWith: "第 3 集")
        XCTAssert(cover.waitForExistence(timeout: 10), "the episodes don't open at the third")
        cover.press(forDuration: 1.2)
        pause(1)
        picture("24 menu of an episode")
        // It switches the module on.
        tap("下载这一集")
        tap("返回")
        tap("模块")
        pause(1)
        tap("下载")
        let done = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '已下载'")).firstMatch
        XCTAssert(done.waitForExistence(timeout: 60), "the download doesn't finish")
        picture("25 downloads")
        tap("选项")
        pause(1)
        picture("26 downloads, options")
        tap("收起")
        pause(1)
        tap("搜索")
        type("灯塔", into: app.textFields.firstMatch)
        pause(3)
        picture("27 search")
    }

    /// Modules from the real list on aroha.win, with what their pages get from the internet.
    func test5Modules() {
        let pages = ["番剧时间表", "动画评分排行", "观看统计"]
        launch()
        tap("模块")
        tap("展开")
        // The first download over the simulator's network sometimes runs out of time. The page then offers another try.
        let first = app.buttons["安装" + pages[0]]
        if !first.waitForExistence(timeout: 15) { button(startingWith: "重试").tap() }
        XCTAssert(first.waitForExistence(timeout: 30), "the list of modules doesn't come")
        XCTAssertFalse(app.buttons["安装自动追番"].exists || app.buttons["安装动漫滤镜"].exists, "a module for the Mac alone is offered")
        picture("28 modules to install")
        for name in pages + ["AniSkip 片头片尾"] { install(name) }
        // It uses the AI service, so it says what it does first.
        tap("安装字幕翻译")
        pause(1)
        picture("29 before installing")
        install("字幕翻译")
        tap("安装语音识别字幕")
        pause(1)
        install("语音识别字幕")
        pause(1)
        picture("30 modules installed")
        // Among those to install they stay where they were, with others of their kind.
        tap("字幕分类")
        pause(1)
        XCTAssert(app.buttons["字幕翻译，已安装"].exists, "an installed module left its kind")
        XCTAssertFalse(app.buttons["AniSkip 片头片尾，已安装"].exists, "a module of another kind is shown")
        picture("30a modules of one kind")
        tap("全部分类")
        tap("收拢")
        pause(1)
        picture("31 modules, pages of installed ones")
        for (index, name) in pages.enumerated() {
            if index > 0 { tap("模块") }
            tap(name)
            pause(8)
            picture("\(32 + index) \(name)")
            app.swipeUp()
            pause(1)
            picture("\(32 + index)a \(name), further down")
            app.swipeDown()
            pause(1)
        }
        tap("选项")
        pause(1)
        picture("35 options of an installed module")
        tap("卸载")
        tap("卸载")
        pause(1)
        XCTAssert(app.buttons["首页"].waitForExistence(timeout: 5), "the page of the removed module stays")
        picture("36 after removing it")
        openShow()
        app.buttons.matching(NSPredicate(format: "label MATCHES %@", ".*(播放|继续)第 \\d+ 集")).firstMatch.tap()
        pause(4)
        tap("模块")
        pause(1)
        picture("37 player, installed modules")
        // On the film, a tap shows the options of a module that has to be told to begin.
        button(startingWith: "字幕翻译").coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.84)), withVelocity: .slow, thenHoldForDuration: 0.5)
        pause(1)
        tap("关闭")
        pause(1)
        tap("字幕翻译")
        XCTAssert(app.switches["开启"].waitForExistence(timeout: 5), "a tap on the film doesn't show the module's options")
        pause(3)
        picture("38 player, translating subtitles")
        tap("返回模块")
        tap("语音识别字幕")
        // Nothing has to be filled in: the phone recognises it itself.
        let begin = app.buttons["识别"].firstMatch
        XCTAssert(begin.waitForExistence(timeout: 10), "the phone can't recognise speech by itself")
        picture("39 player, recognising speech")
        begin.tap()
        // The model is downloaded first. At the end the same button offers to do it again.
        let isDone = app.buttons["重新识别"].firstMatch.waitForExistence(timeout: 240)
        picture("40 player, speech recognised")
        XCTAssert(isDone, "the speech isn't recognised")
        XCTAssertFalse(app.staticTexts["没有听到对白"].exists, "nothing was heard in the film")
        tap("关闭")
        pause(2)
        picture("41 player, recognised subtitles")
        keepScreenshot()
        tap("返回")
    }

    /// The system asks for permission with the first one, and what the player says is gone soon after.
    private func keepScreenshot() {
        let allow = ["Allow", "允许"].map { XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons[$0] }
        for _ in 0..<3 {
            tap("截图")
            if app.staticTexts["已存到相册"].waitForExistence(timeout: 4) { return picture("42 player, screenshot kept") }
            allow.first(where: \.exists)?.tap()
            pause(2)
        }
        picture("42 player, no screenshot")
        XCTFail("the screenshot isn't kept")
    }

    func testModulesAlone() {
        signIn()
        test5Modules()
    }

    /// An iPad: the bar at the left and the modules beside it. It goes on after a fault, as few of its steps need the one
    /// before, and signs in for the next part.
    func testWidePagesAlone() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .landscapeLeft
        pause(2)
        picture("50 wide, home without a server")
        signIn()
        pause(3)
        picture("51 wide, home")
        XCTAssertLessThan(app.buttons["模块"].firstMatch.frame.maxX, 100, "the bar isn't at the left")
        tap("模块")
        pause(1)
        picture("52 wide, modules")
        button(startingWith: "弹幕").tap()
        pause(1)
        picture("53 wide, options of a module")
        tap("收起")
        XCTAssert(app.buttons["收起"].waitForNonExistence(timeout: 5), "the modules stay open")
        pause(1)
        openCard("编辑首页", "54 wide, editing the home page")
        // Pulled out with a finger, and pushed back.
        let home = app.buttons["首页"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        home.press(forDuration: 0.05, thenDragTo: home.withOffset(CGVector(dx: 260, dy: 0)))
        XCTAssert(app.buttons["收起"].waitForExistence(timeout: 5), "the modules can't be pulled out")
        home.withOffset(CGVector(dx: 200, dy: 0)).press(forDuration: 0.05, thenDragTo: home.withOffset(CGVector(dx: -40, dy: 0)))
        XCTAssert(app.buttons["收起"].waitForNonExistence(timeout: 5), "the modules can't be pushed back")
        launch(["-shell.bar", "(home, libraries, settings)"])
        tap("模块")
        pause(1)
        picture("55 wide, every page in the bar")
        tap("设置")
        pause(1)
        picture("56 wide, settings")
        tap("媒体库")
        pause(2)
        picture("57 wide, libraries")
        openCard("编辑媒体库", "57a wide, editing the libraries")
        tap("动画")
        pause(2)
        picture("58 wide, library")
        XCUIDevice.shared.orientation = .portrait
        pause(2)
        picture("58a upright, library")
        tap("首页")
        pause(2)
        picture("58b upright, home")
        tap("模块")
        pause(1)
        picture("58c upright, modules")
    }

    /// Options opened from a page have a card of their own. A second tap tells one that was lost from one that does nothing.
    private func openCard(_ name: String, _ title: String) {
        tap(name)
        let close = app.buttons["收起"].firstMatch
        if !close.waitForExistence(timeout: 3) {
            picture(title + ", after one tap")
            tap(name)
            XCTFail("\(name) opens nothing at the first tap, and at the second \(close.waitForExistence(timeout: 3) ? "it does" : "neither")")
        }
        pause(1)
        picture(title)
        if close.exists { tap("收起") }
        pause(1)
    }

    /// An iPad: options that leave the film's buttons where they are, also when it is turned.
    func testWidePlayerAlone() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .landscapeLeft
        openShow()
        pause(1)
        picture("59 wide, show")
        XCTAssert(app.buttons["首页"].firstMatch.isHittable, "the bar leaves beside a show")
        app.buttons.matching(NSPredicate(format: "label MATCHES %@", ".*(播放|继续)第 \\d+ 集")).firstMatch.tap()
        pause(4)
        picture("60 wide, player")
        // While a film plays, the simulator takes very long to say what is on such a large screen.
        pauseFilm()
        pause(1)
        let time = app.descendants(matching: .any).matching(identifier: "进度").firstMatch, width = time.frame.width
        tap("模块")
        pause(1)
        picture("61 wide, player, modules")
        XCTAssertEqual(time.frame.width, width, accuracy: 2, "the options push the timeline aside")
        tap("弹幕")
        pause(1)
        picture("62 wide, player, options of a module")
        XCUIDevice.shared.orientation = .portrait
        pause(3)
        picture("63 upright, player, options of a module")
        tap("关闭")
        pause(1)
        picture("64 upright, player")
        tap("返回")
        pause(3)
        picture("65 upright, show")
    }

    /// The button says so once the film stands still. A second tap tells one that was lost from one that does nothing.
    private func pauseFilm() {
        tap("暂停")
        let play = app.buttons["播放"].firstMatch
        guard !play.waitForExistence(timeout: 15) else { return }
        picture("the film goes on after 暂停")
        tap("暂停")
        XCTFail("the film isn't paused at the first tap, and at the second \(play.waitForExistence(timeout: 15) ? "it is" : "neither")")
    }

    private func install(_ name: String) {
        tap("安装" + name)
        let button = app.buttons["安装" + name]
        XCTAssert(button.waitForNonExistence(timeout: 30), "\(name) isn't installed")
    }

    /// Whether the app always leaves soon after a film. Now and then it took a minute, so it is tried many times.
    func testQuitting() {
        continueAfterFailure = true
        signIn()
        for round in 1...12 {
            openShow()
            let play = app.buttons.matching(NSPredicate(format: "label MATCHES %@", ".*(播放|继续)第 \\d+ 集")).firstMatch
            guard play.waitForExistence(timeout: 10) else { XCTFail("no play button"); continue }
            play.tap()
            pause(5)
            tap("返回")
            let rest = [0.5, 3, 10][round % 3]
            pause(rest)
            let start = Date()
            app.terminate()
            let taken = Date().timeIntervalSince(start)
            print("QUIT \(round), \(rest) s after the film: \(String(format: "%.1f", taken)) s")
            XCTAssertLessThan(taken, 10, "the app takes long to quit")
        }
    }

    /// Every swipe has to lead to the next recommendation.
    func testSwipesAlone() {
        continueAfterFailure = true
        signIn()
        pause(3)
        let feed = button(startingWith: "推荐：")
        XCTAssert(feed.waitForExistence(timeout: 20), "no recommendations")
        for round in 1...8 {
            let before = feed.label
            drag(from: (0.8, 0.3), to: (0.2, 0.3))
            pause(2)
            let after = feed.label
            print("SWIPE \(round): \(before) -> \(after)")
            XCTAssertNotEqual(before, after, "swipe \(round) doesn't lead to the next recommendation")
        }
        picture("70 home, after the swipes")
    }

    /// In a small window on an iPad the system's buttons lie over the upper left corner. Nothing may be below them.
    func testSmallWindowWideAlone() {
        continueAfterFailure = true
        signIn()
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        screen.coordinate(withNormalizedOffset: CGVector(dx: 0.985, dy: 0.99))
            .press(forDuration: 0.3, thenDragTo: screen.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.7)))
        pause(3)
        let window = app.windows.firstMatch.frame
        XCTAssertLessThan(window.width, 600, "the window didn't get smaller")
        picture("80 small window, home")
        tap("媒体库")
        pause(2)
        picture("81 small window, libraries")
        checkCorner(app.staticTexts["媒体库"].firstMatch, of: window)
        button(startingWith: "动画").tap()
        pause(2)
        picture("82 small window, library")
        checkCorner(app.buttons["返回"].firstMatch, of: window)
        button(startingWith: "纸灯塔").tap()
        pause(2)
        picture("83 small window, show")
        checkCorner(app.buttons["返回"].firstMatch, of: window)
        app.buttons.matching(NSPredicate(format: "label MATCHES %@", ".*(播放|继续)第 \\d+ 集")).firstMatch.tap()
        pause(4)
        pauseFilm()
        picture("84 small window, player")
        checkCorner(app.buttons["返回"].firstMatch, of: window)
    }

    /// `window`: where it was found at first. Over a film the first window is another one, at the edge of the screen.
    private func checkCorner(_ element: XCUIElement, of window: CGRect) {
        let start = element.frame.minX - window.minX
        print("WINDOW \(element.label) starts at \(start)")
        XCTAssertGreaterThanOrEqual(start, 60, "\(element.label) lies below the buttons of the window")
    }

    /// A friend is in a room already, and the phone goes there by the link: the same episode, writing, the microphone, and
    /// each of the two stopping the film for both. Over the real room server.
    func testTogetherAlone() {
        signIn()
        tap("模块")
        pause(1)
        if app.buttons["展开"].exists { tap("展开") }
        button(startingWith: "一起看").tap()
        pause(1)
        picture("90 together, options without a room")
        tap("收起")
        let friend = Friend(name: "小夏", episode: WatchMedia(title: "纸灯塔", episode: 2))
        // A simulator that has just started can take longer to check a certificate than the ten seconds an attempt has.
        XCTAssert(wait(90) { friend.party.state != nil }, "the friend doesn't get into the room")
        // Not `app.open`: that starts the app anew, without its launch arguments.
        XCUIDevice.shared.system.open(friend.party.invite.appURL)
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons
        for _ in 0..<15 where !app.buttons["加入"].exists {
            ["Open", "打开"].map { system[$0] }.first(where: \.exists)?.tap()
            pause(1)
        }
        XCTAssert(app.buttons["加入"].exists, "the link doesn't open")
        pause(1)
        picture("91 together, invitation")
        tap("加入")
        // Neither copy has a number that both know, so the viewer has to say.
        XCTAssert(app.buttons["是"].waitForExistence(timeout: 30), "the episode isn't found")
        pause(1)
        picture("92 together, is it this episode")
        tap("是")
        XCTAssert(wait(30) { friend.party.members.contains { !$0.isMe && $0.ready } }, "the film doesn't open")
        pause(3)
        picture("93 together, film")
        friend.party.send(chat: "来啦，这集我等了好久")
        pause(1.5)
        picture("94 together, a friend writes")
        button(startingWith: "聊天").tap()
        let field = app.textFields["说点什么"].firstMatch
        XCTAssert(field.waitForExistence(timeout: 10), "the conversation doesn't open")
        pause(1)
        picture("95 together, conversation")
        field.tap()
        pause(1)
        XCTAssert(field.isHittable, "the keyboard covers the field")
        picture("96 together, writing")
        field.typeText("我也是\n")
        XCTAssert(wait(10) { friend.party.chat.contains { $0.text == "我也是" && !$0.isMine } }, "the friend doesn't get the message")
        tap("关闭")
        talk(friend)
        friend.party.act(.pause)
        XCTAssert(app.buttons["播放"].firstMatch.waitForExistence(timeout: 15), "the friend can't pause the film")
        pause(1)
        picture("98 together, the friend paused")
        tap("播放")
        XCTAssert(wait(15) { friend.party.state?.paused == false }, "the film doesn't go on for the friend")
        tap("暂停")
        XCTAssert(wait(15) { friend.party.state?.paused == true }, "the film isn't paused for the friend")
        button(startingWith: "一起看，").tap()
        pause(1)
        tap("画面早 0.1 秒")
        pause(1)
        picture("99 together, options in the room")
        tap("关闭")
        tap("返回")
        pause(3)
        picture("99a together, without the film")
        tap("聊天")
        pause(2)
        picture("99b together, conversation without the film")
        app.swipeDown(velocity: .fast)
        pause(1)
        if field.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap() }
        button(startingWith: "一起看，").tap()
        XCTAssert(app.buttons["更多"].waitForExistence(timeout: 30), "the way back doesn't lead to the film")
        pause(3)
        button(startingWith: "一起看，").tap()
        pause(1)
        let leave = app.buttons["离开房间"].firstMatch
        for _ in 0..<4 where !leave.isHittable { drag(from: (0.8, 0.7), to: (0.8, 0.35)) }
        leave.tap()
        XCTAssert(wait(15) { friend.party.members.count == 1 }, "the friend isn't left alone")
        pause(1)
        picture("99c together, after leaving")
        friend.party.leave()
    }

    /// The system asks for permission the first time.
    private func talk(_ friend: Friend) {
        tap("打开麦克风")
        let allow = ["Allow", "允许", "OK"].map { XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons[$0] }
        for _ in 0..<10 where !app.buttons["关闭麦克风"].exists {
            allow.first(where: \.exists)?.tap()
            pause(1)
        }
        XCTAssert(wait(10) { friend.party.members.contains { !$0.isMe && !$0.muted } }, "the friend doesn't see the microphone open")
        picture("97 together, microphone open")
        tap("关闭麦克风")
        XCTAssert(wait(10) { friend.party.members.contains { !$0.isMe && $0.muted } }, "the microphone stays open")
    }

    private func wait(_ seconds: Double, until isSo: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !isSo() {
            if Date() > end { return false }
            pause(0.1)
        }
        return true
    }

    private func signIn() {
        tap("首页")
        tap("添加服务器")
        type(Self.server, into: app.textFields.element(boundBy: 0))
        type("viewer", into: app.textFields.element(boundBy: 1))
        type("password", into: app.secureTextFields.firstMatch)
        picture("05 sign in")
        tap("登录")
        let resume = app.descendants(matching: .any).matching(identifier: "继续观看").firstMatch
        XCTAssert(resume.waitForExistence(timeout: 30), "no home page after signing in")
        declinePassword()
    }

    /// From the shows being watched, not through the libraries.
    private func openShow() {
        launch(["-plugin.aroha.bangumi.enabled", "YES", "-shell.bar", "(home, libraries, watching)"])
        tap("追番")
        let show = button(startingWith: "纸灯塔")
        XCTAssert(show.waitForExistence(timeout: 20), "the show isn't among those being watched")
        show.tap()
        pause(2)
    }

    /// Beside the button in the middle, and not so far that it could begin a double tap.
    private func tapFilm() { app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.3)).tap() }

    /// The server has to know how far the film was watched.
    private func checkReports() throws {
        struct Report: Decodable { let path: String, position: Double }
        let data = try Data(contentsOf: URL(string: Self.server + "/standin/reports")!)
        let last = try JSONDecoder().decode([Report].self, from: data).last { $0.path.hasSuffix("/Stopped") }
        XCTAssertGreaterThan(last?.position ?? 0, 3, "the server wasn't told where the film was left")
    }

    /// The system offers to keep the password a few seconds after signing in, over everything else. A tap while the offer
    /// is still coming up does nothing, so it is repeated until the offer is gone.
    private func declinePassword() {
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        var wasOffered = false
        for _ in 0..<10 {
            let no = ["Not Now", "以后"].flatMap { [app.buttons[$0], system.buttons[$0]] }.first(where: \.exists)
            if let no { no.tap() } else if wasOffered { return }
            wasOffered = wasOffered || no != nil
            pause(1)
        }
        if wasOffered { XCTFail("the offer to keep the password doesn't go away") }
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

    private func button(startingWith label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }

    /// The one that can be touched, where a page below has a button of the same name.
    private func tap(_ label: String) {
        let all = app.buttons.matching(identifier: label)
        guard all.firstMatch.waitForExistence(timeout: 10) else {
            picture("missing \(label)")
            return XCTFail("no button \(label)")
        }
        let found = all.allElementsBoundByIndex.first { $0.isHittable } ?? all.firstMatch
        print("TAP \(label): \(found.frame), one of \(all.count)")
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

/// Another member of a room, whose film only exists as numbers.
@MainActor
private final class Friend: WatchPlayer {
    private(set) var party: WatchParty!
    private var media: WatchMedia?
    private var isPaused = true, speed = 1.0, place = 0.0, since = Date()

    init(name: String, episode: WatchMedia) {
        party = WatchParty(invite: WatchInvite(), name: name, player: self)
        party.join()
        party.act(.open(episode, at: 0))
    }

    private var position: Double { isPaused ? place : place + Date().timeIntervalSince(since) * speed }

    var watchSnapshot: WatchSnapshot { WatchSnapshot(media: media, position: position, duration: 1440, paused: isPaused, speed: speed, ready: media != nil) }

    func perform(_ command: WatchCommand) {
        (place, since) = (position, Date())
        switch command {
        case .open(let media): (self.media, place, isPaused) = (media, 0, false)
        case .play: isPaused = false
        case .pause: isPaused = true
        case .seek(let position): place = position
        case .speed(let speed): self.speed = speed
        }
    }
}
