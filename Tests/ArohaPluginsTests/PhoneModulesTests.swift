import Foundation
import Testing
@testable import ArohaPages

/// What the phone's bars hold as modules are switched on, placed and switched off.
@MainActor @Suite struct PhoneModulesTests {
    /// Settings of nobody.
    private final class Phone {
        let domain = "phone-modules-test-" + UUID().uuidString
        let defaults: UserDefaults
        var danmaku = false

        init() throws { defaults = try #require(UserDefaults(suiteName: domain)) }
        deinit { defaults.removePersistentDomain(forName: domain) }

        @MainActor func launch() -> PhoneModules {
            PhoneModules(danmaku: .init(get: { [unowned self] in danmaku }, set: { [unowned self] in danmaku = $0 }), defaults: defaults)
        }
    }

    @Test func aNewPhoneHasEverythingOff() throws {
        let phone = try Phone(), modules = phone.launch()
        #expect(PhoneModules.Module.allCases.allSatisfy { !modules.isOn($0) })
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
}
