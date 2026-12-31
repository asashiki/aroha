import ArohaCore
import Foundation
import Testing
@testable import ArohaPages

/// The shelves of the phone's home page.
@MainActor @Suite struct PhoneHomeTests {
    private func withSettings(_ body: (UserDefaults) throws -> Void) throws {
        let domain = "phone-home-test-" + UUID().uuidString, defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        try body(defaults)
    }

    @Test func theOrderStaysWithAShelfThatIsNotOffered() throws {
        try withSettings { defaults in
            // 追番 is a module that is off, so the panel doesn't list it.
            PhoneHome(defaults: defaults).arrange([.latest, .libraries, .resume])
            #expect(PhoneHome(defaults: defaults).order == [.latest, .libraries, .resume, .next])
        }
    }

    @Test func hidingAShelfKeepsWhatElseIsHidden() throws {
        try withSettings { defaults in
            let key = SettingKey.homeHiddenSections.rawValue
            defaults.set(HomeModel.encodeHidden(["plugin:ranking"]), forKey: key)
            let home = PhoneHome(defaults: defaults)
            home.set(.resume, hidden: true)
            #expect(PhoneHome(defaults: defaults).isHidden(.resume))
            home.set(.resume, hidden: false)
            #expect(HomeModel.decodeHidden(defaults.string(forKey: key) ?? "") == ["plugin:ranking"])
        }
    }

    @Test func whatWasAddedLastComesFirstAndOnce() {
        func item(_ id: String, _ day: Double?) -> MediaItem {
            var item = MediaItem(ref: ItemRef(serverId: "s", itemId: id), kind: .series, title: id)
            item.dateAdded = day.map { Date(timeIntervalSince1970: $0 * 86400) }
            return item
        }
        let all = PhoneHome.latest([[item("a", 3), item("b", 1)], [item("c", 2), item("a", 3), item("d", nil)]])
        #expect(all.map(\.title) == ["a", "c", "b", "d"])
    }
}
