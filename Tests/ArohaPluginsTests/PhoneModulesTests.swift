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
        #expect(modules.bar == [.libraries] && modules.inPlayer.isEmpty)
    }

    @Test func onlyPagesThatAreOnGetIntoTheBar() throws {
        let phone = try Phone(), modules = phone.launch()
        modules.put(.module(.watching))
        #expect(modules.bar == [.libraries])
        modules.set(.danmaku, on: true)
        modules.put(.module(.danmaku))
        #expect(modules.bar == [.libraries] && phone.danmaku)
        modules.set(.watching, on: true)
        #expect(modules.bar == [.libraries])
        modules.put(.module(.watching), at: 0)
        #expect(modules.bar == [.module(.watching), .libraries])
    }

    @Test func aFullBarGivesUpThePlaceAimedAt() throws {
        let phone = try Phone(), modules = phone.launch()
        for module in [PhoneModules.Module.watching, .downloads, .favorites] { modules.set(module, on: true) }
        modules.put(.module(.watching))
        modules.put(.module(.downloads))
        #expect(modules.bar == [.libraries, .module(.downloads)])
        modules.put(.module(.favorites), at: 0)
        #expect(modules.bar == [.module(.favorites), .module(.downloads)])
        modules.put(.module(.favorites), at: 1)
        #expect(modules.bar == [.module(.downloads), .module(.favorites)])
        modules.takeOut(.module(.downloads))
        modules.takeOut(.module(.favorites))
        #expect(modules.bar.isEmpty && phone.launch().bar.isEmpty)
    }

    @Test func aModuleLeavesTheBarWhileItIsOff() throws {
        let phone = try Phone(), modules = phone.launch()
        modules.set(.watching, on: true)
        modules.put(.module(.watching))
        modules.set(.watching, on: false)
        #expect(modules.bar == [.libraries] && phone.launch().bar == [.libraries])
        modules.set(.watching, on: true)
        #expect(modules.bar == [.libraries, .module(.watching)] && phone.launch().bar == modules.bar)
    }

    /// The bar of the first trial versions held 追番 without asking, and could hold single libraries.
    @Test func whatNoLongerFitsIsLeftOut() throws {
        let phone = try Phone()
        phone.defaults.set(["library:server/1", "watching", "libraries"], forKey: PhoneModules.barKey)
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
