import Foundation
import Testing
@testable import ArohaPages

/// What the phone's bars hold as modules are switched on, placed and switched off.
@MainActor @Suite struct PhoneModulesTests {
    /// Settings of nobody.
    private final class Phone {
        let domain = "phone-modules-test-" + UUID().uuidString
        let defaults: UserDefaults
        var danmaku = false, together = false, watching = false

        init() throws { defaults = try #require(UserDefaults(suiteName: domain)) }
        deinit { defaults.removePersistentDomain(forName: domain) }

        /// Installed, and whether it is on. A "page" has one, anything else works in the player.
        var scripts: [String: Bool] = [:]

        @MainActor func launch() -> PhoneModules {
            PhoneModules(danmaku: .init(get: { [unowned self] in danmaku }, set: { [unowned self] in danmaku = $0 }),
                         together: .init(get: { [unowned self] in together }, set: { [unowned self] in together = $0 }),
                         watching: .init(get: { [unowned self] in watching }, set: { [unowned self] in watching = $0 }),
                         scripts: .init(all: { [unowned self] in scripts.keys.sorted() }, isOn: { [unowned self] in scripts[$0] == true },
                                        set: { [unowned self] in scripts[$0] = $1 }, hasPage: { [unowned self] in scripts[$0] != nil && $0 == "page" },
                                        worksInPlayer: { [unowned self] in scripts[$0] != nil && $0 != "page" }, isTool: { $0 == "tool" }),
                         defaults: defaults)
        }
    }

    @Test func aNewPhoneHasEverythingOff() throws {
        let phone = try Phone(), modules = phone.launch()
        #expect(modules.all == PhoneModules.Module.own && modules.all.allSatisfy { !modules.isOn($0) })
        #expect(modules.bar == [.home, .libraries] && modules.inPlayer.isEmpty)
    }

    @Test func everyPageCanBeMovedAndTakenOut() throws {
        let phone = try Phone(), modules = phone.launch()
        modules.put(.home, at: 1)
        #expect(modules.bar == [.libraries, .home])
        modules.put(.settings, at: 0)
        #expect(modules.bar == [.settings, .libraries, .home] && phone.launch().bar == modules.bar)
        for page in modules.bar { modules.takeOut(page) }
        #expect(modules.bar.isEmpty && phone.launch().bar.isEmpty)
        modules.put(.home)
        #expect(modules.bar == [.home])
    }

    @Test func aModulePutIntoTheBarIsSwitchedOn() throws {
        let phone = try Phone(), modules = phone.launch()
        modules.put(.module(.downloads), at: 1)
        #expect(modules.isOn(.downloads) && modules.bar == [.home, .module(.downloads), .libraries])
        #expect(phone.launch().isOn(.downloads) && phone.launch().bar == modules.bar)
        // 弹幕 has no page to stand there for.
        modules.put(.module(.danmaku))
        #expect(!phone.danmaku && modules.bar == [.home, .module(.downloads), .libraries])
        // Nor has 一起看, whose place is over the film: there a tap shows its options.
        modules.put(.module(.together))
        #expect(!phone.together && modules.isTool(.together) && modules.putInPlayer(.together) && modules.inPlayer == [.together])
    }

    @Test func aFullBarGivesUpThePlaceAimedAt() throws {
        let phone = try Phone(), modules = phone.launch()
        modules.put(.module(.watching))
        modules.put(.module(.downloads))
        #expect(modules.bar == [.home, .libraries, .module(.downloads)])
        modules.put(.settings, at: 0)
        #expect(modules.bar == [.settings, .libraries, .module(.downloads)])
        modules.put(.settings, at: 2)
        #expect(modules.bar == [.libraries, .module(.downloads), .settings])
    }

    @Test func aModuleLeavesTheBarWhileItIsOff() throws {
        let phone = try Phone(), modules = phone.launch()
        modules.put(.module(.watching))
        modules.set(.watching, on: false)
        #expect(modules.bar == [.home, .libraries] && phone.launch().bar == [.home, .libraries])
        modules.set(.watching, on: true)
        #expect(modules.bar == [.home, .libraries, .module(.watching)] && phone.launch().bar == modules.bar)
    }

    @Test func aModuleComingBackPushesOutOnlyThePlaceAimedAt() throws {
        let phone = try Phone()
        phone.defaults.set(["watching", "home", "libraries", "settings"], forKey: PhoneModules.barKey)
        let modules = phone.launch()
        #expect(modules.bar == [.home, .libraries, .settings])
        modules.put(.module(.watching), at: 1)
        #expect(modules.bar == [.home, .module(.watching), .settings])
    }

    @Test func unknownPagesAreLeftOut() throws {
        let phone = try Phone()
        phone.defaults.set(["library:server/1", "libraries"], forKey: PhoneModules.barKey)
        #expect(phone.launch().bar == [.libraries])
    }

    @Test func thePlayerKeepsWhatWasPutThere() throws {
        let phone = try Phone(), modules = phone.launch()
        #expect(!modules.putInPlayer(.watching))
        #expect(modules.putInPlayer(.danmaku) && modules.putInPlayer(.danmaku))
        #expect(modules.inPlayer == [.danmaku] && phone.launch().inPlayer == [.danmaku])
        modules.takeOutOfPlayer(.danmaku)
        #expect(phone.launch().inPlayer.isEmpty)
    }

    @Test func anInstalledModuleKeepsItsPlaceWhileItIsGone() throws {
        let phone = try Phone()
        phone.scripts = ["page": false, "tool": true]
        let modules = phone.launch()
        modules.put(.module(.script("page")), at: 0)
        #expect(phone.scripts["page"] == true && modules.bar == [.module(.script("page")), .home, .libraries])
        #expect(!modules.putInPlayer(.script("page")) && modules.putInPlayer(.script("tool")))
        phone.scripts = [:]
        #expect(phone.launch().bar == [.home, .libraries] && phone.launch().inPlayer.isEmpty)
        phone.scripts = ["page": true, "tool": false]
        #expect(phone.launch().bar == modules.bar && phone.launch().inPlayer == [.script("tool")])
    }

    @Test func theWindowDecidesWhatFits() {
        typealias Window = PhoneModules.Window
        for (width, height) in [(375.0, 667.0), (667, 375), (440, 956), (932, 430)] {
            let phone = Window(width: width, height: height)
            #expect(!phone.isWide && phone.barRoom == 3 && phone.playerRoom == 3)
        }
        let pad = Window(width: 1210, height: 834), upright = Window(width: 834, height: 1210), half = Window(width: 600, height: 834)
        #expect(pad.isWide && pad.barRoom == 7 && pad.playerRoom == 6 && upright == pad)
        #expect(!half.isWide && half.barRoom == 5 && half.playerRoom == 6)
        #expect(Window(width: 900, height: 480).barRoom == 3)
    }

    @Test func aSmallerWindowKeepsWhatItHasNoRoomFor() throws {
        let phone = try Phone(), modules = phone.launch(), large = PhoneModules.Window(width: 1210, height: 834), small = PhoneModules.Window(width: 375, height: 667)
        phone.scripts = ["a": true, "b": true, "c": true, "d": true]
        modules.window = large
        for page in [PhoneModules.Page.settings, .module(.watching), .module(.downloads)] { modules.put(page) }
        for id in ["a", "b", "c", "d"] { #expect(modules.putInPlayer(.script(id))) }
        modules.window = small
        #expect(modules.bar == [.home, .libraries, .settings] && modules.inPlayer == [.script("a"), .script("b"), .script("c")])
        modules.put(.settings, at: 0)
        modules.takeOutOfPlayer(.script("a"))
        modules.window = large
        #expect(modules.bar == [.settings, .home, .libraries, .module(.watching), .module(.downloads)])
        #expect(modules.inPlayer == [.script("b"), .script("c"), .script("d")])
    }
}
