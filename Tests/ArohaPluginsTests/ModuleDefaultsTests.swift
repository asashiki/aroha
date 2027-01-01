import ArohaBangumi
import Foundation
import Testing
@testable import ArohaCore
@testable import ArohaPluginSDK
@testable import ArohaPlugins

/// Who keeps the modules that are no longer on by default, and who sees the hint about one of them.
@MainActor @Suite struct ModuleDefaultsTests {
    private let ids = ["test.one", "test.two"]

    /// Settings and a data folder of nobody.
    private final class Mac {
        let domain = "module-defaults-test-" + UUID().uuidString
        let defaults: UserDefaults
        let support = FileManager.default.temporaryDirectory.appendingPathComponent("module-defaults-" + UUID().uuidString)

        init() throws {
            defaults = try #require(UserDefaults(suiteName: domain))
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        }
        deinit {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: support)
        }

        @discardableResult func launch(_ ids: [String], later: [String] = []) -> ModuleDefaults.User {
            ModuleDefaults.settle(keepingOn: ids, later: later, defaults: defaults, domain: domain, support: support)
        }
        func isOn(_ id: String) -> Bool? { defaults.object(forKey: "plugin.\(id).enabled") as? Bool }
        /// What every version before this one did at launch.
        func ranBefore() { defaults.set("monochrome", forKey: SettingKey.themeAccent.rawValue) }
    }

    @Test func modulesAreOffUnlessSomethingSaysOtherwise() {
        #expect(!QualityPlugin.manifest.enabledByDefault)
        #expect(!BangumiPlugin.manifest.enabledByDefault)
        #expect(!DanmakuPlugin.manifest.enabledByDefault)
    }

    /// 2.4 left its answer while 弹幕 was still on by default, also for those it called new.
    @Test(arguments: ["new", "existing"]) func upgradeFrom24KeepsDanmaku(answer: String) throws {
        let mac = try Mac(), decided = try Mac()
        for each in [mac, decided] {
            each.ranBefore()
            each.defaults.set(answer, forKey: ModuleDefaults.marker)
        }
        decided.defaults.set(false, forKey: "plugin.test.later.enabled")
        for each in [mac, decided] { #expect(each.launch(ids, later: ["test.later"]).rawValue == answer) }
        #expect(mac.isOn("test.later") == true)
        #expect(decided.isOn("test.later") == false)
        // 2.4 has settled these.
        #expect(ids.allSatisfy { mac.isOn($0) == nil })

        mac.defaults.removeObject(forKey: "plugin.test.later.enabled")
        mac.launch(ids, later: ["test.later"])
        #expect(mac.isOn("test.later") == nil)
    }

    @Test func newUserGetsThemOffAndStaysNew() throws {
        let mac = try Mac()
        // What only reading the paths leaves behind.
        try FileManager.default.createDirectory(at: mac.support.appendingPathComponent("credentials"), withIntermediateDirectories: true)
        #expect(mac.launch(ids, later: ["test.later"]) == .new)
        #expect((ids + ["test.later"]).allSatisfy { mac.isOn($0) == nil })

        // The first launch then writes settings and files like any other. The second must not take that for an old user.
        mac.ranBefore()
        try Data("x".utf8).write(to: mac.support.appendingPathComponent("works.sqlite"))
        #expect(mac.launch(ids, later: ["test.later"]) == .new)
        #expect((ids + ["test.later"]).allSatisfy { mac.isOn($0) == nil })
    }

    @Test func upgradeKeepsWhatWasOnAndEveryChoice() throws {
        let mac = try Mac()
        mac.ranBefore()
        mac.defaults.set(false, forKey: "plugin.test.two.enabled")
        #expect(mac.launch(ids) == .existing)
        #expect(mac.isOn("test.one") == true)
        #expect(mac.isOn("test.two") == false)

        // Switched off after the upgrade: the next launch leaves it off.
        mac.defaults.set(false, forKey: "plugin.test.one.enabled")
        #expect(mac.launch(ids) == .existing)
        #expect(mac.isOn("test.one") == false)
    }

    /// With the real modules, the way the app does it at launch.
    @Test func upgradeKeepsTheRealModules() throws {
        let upgraded = try Mac(), new = try Mac()
        upgraded.ranBefore()
        #expect(BuiltinPlugins.settleDefaults(upgraded.defaults, domain: upgraded.domain, support: upgraded.support) == .existing)
        #expect(BuiltinPlugins.settleDefaults(new.defaults, domain: new.domain, support: new.support) == .new)
        for id in ["aroha.quality", BangumiStore.pluginId, "aroha.danmaku"] {
            #expect(upgraded.isOn(id) == true)
            #expect(new.isOn(id) == nil)
        }
    }

    @Test func dataWithoutSettingsIsAnUpgradeToo() throws {
        let mac = try Mac()
        let folder = mac.support.appendingPathComponent("credentials")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: mac.support.appendingPathComponent(".DS_Store"))
        try Data("x".utf8).write(to: folder.appendingPathComponent("token"))
        #expect(mac.launch(ids) == .existing)
        #expect(mac.isOn("test.one") == true)
    }

    /// The app went down between the first switch and the answer.
    @Test func interruptedDecisionIsFinished() throws {
        let mac = try Mac()
        mac.ranBefore()
        mac.defaults.set(true, forKey: "plugin.test.one.enabled")
        #expect(mac.launch(ids) == .existing)
        #expect(ids.allSatisfy { mac.isOn($0) == true })
    }

    /// Settings given to one launch, or to every app, say nothing about earlier use.
    @Test func settingsFromElsewhereAreNoSign() throws {
        let mac = try Mac()
        mac.defaults.setVolatileDomain([SettingKey.appearanceMode.rawValue: "dark"], forName: "module-defaults-test")
        defer { mac.defaults.removeVolatileDomain(forName: "module-defaults-test") }
        #expect(mac.launch(ids) == .new)
    }

    @Test func backupNeitherCarriesNorChangesTheDecision() throws {
        let old = try Mac(), new = try Mac()
        old.ranBefore()
        old.launch(ids)
        new.launch(ids)
        new.defaults.set(true, forKey: "plugin.test.two.enabled")
        let backup = try SettingsBackup.exportJSON(includeServers: false, defaults: old.defaults, accounts: [])
        _ = try SettingsBackup.importJSON(backup, defaults: new.defaults, existingAccounts: []) { _ in }
        #expect(new.defaults.string(forKey: SettingKey.themeAccent.rawValue) == "monochrome")
        #expect(new.launch(ids) == .new)
        #expect(new.isOn("test.one") == nil)
        #expect(new.isOn("test.two") == true)
    }

    // MARK: The hint

    @Test func hintComesOnceAtTheFirstVideo() throws {
        let mac = try Mac()
        mac.launch(ids)
        let hint = QualityHint(defaults: mac.defaults)
        // Nothing open, or music.
        hint.videoChanged(isPlaying: false, isOpen: false)
        #expect(!hint.isVisible)
        // Still loading.
        hint.videoChanged(isPlaying: false, isOpen: true)
        #expect(!hint.isVisible)
        hint.videoChanged(isPlaying: true, isOpen: true)
        #expect(hint.isVisible)
        // A pause leaves it, the end of the film doesn't.
        hint.videoChanged(isPlaying: false, isOpen: true)
        #expect(hint.isVisible)
        hint.videoChanged(isPlaying: false, isOpen: false)
        #expect(!hint.isVisible)
        hint.videoChanged(isPlaying: true, isOpen: true)
        #expect(!hint.isVisible)

        let relaunched = QualityHint(defaults: mac.defaults)
        relaunched.videoChanged(isPlaying: true, isOpen: true)
        #expect(!relaunched.isVisible)
    }

    @Test func hintIsOnlyForNewUsersWhoNeverUsedTheSwitch() throws {
        let upgraded = try Mac()
        upgraded.ranBefore()
        upgraded.launch(ids)
        let first = QualityHint(defaults: upgraded.defaults)
        first.videoChanged(isPlaying: true, isOpen: true)
        #expect(!first.isVisible)

        for choice in [true, false] {
            let mac = try Mac()
            mac.launch(ids)
            mac.defaults.set(choice, forKey: "plugin.\(QualityPlugin.id).enabled")
            let hint = QualityHint(defaults: mac.defaults)
            hint.videoChanged(isPlaying: true, isOpen: true)
            #expect(!hint.isVisible)
        }
    }
}
