import Foundation
import Testing
import ArohaCore
@testable import ArohaPluginSDK
@testable import ArohaUI

private let library = SidebarItem.library(Library(serverId: "home", itemId: "1", name: "番剧", collectionType: "tvshows", imageTag: nil))
private let serverPages: [SidebarItem] = [.search, library, .liveTV(serverId: "home")]
private let module = SidebarItem.plugin("aroha.stats.page")

@Test func aServersPagesGiveWayToHomeWithoutOne() {
    for item in serverPages {
        #expect(Entry.page(item, hasServer: false, pages: []) == .home)
        #expect(Entry.page(item, hasServer: true, pages: []) == item)
    }
}

@Test(arguments: [true, false])
func modulesNeedNoServer(hasServer: Bool) {
    #expect(Entry.page(.modules, hasServer: hasServer, pages: []) == .modules)
    #expect(Entry.page(module, hasServer: hasServer, pages: ["aroha.stats.page"]) == module)
}

@Test(arguments: [true, false])
func aPageThatIsGoneGivesWayToHome(hasServer: Bool) {
    #expect(Entry.page(module, hasServer: hasServer, pages: ["aroha.schedule.week"]) == .home)
}

@Test func signingInTakesTheWindowOnlyWhenThereIsNothingElse() {
    #expect(Entry.isWelcome(.home, hasServer: false, hasInstalledPages: false, isInside: false))
    #expect(!Entry.isWelcome(.home, hasServer: true, hasInstalledPages: false, isInside: false))
    #expect(!Entry.isWelcome(.home, hasServer: false, hasInstalledPages: true, isInside: false))
    // A link to a module.
    #expect(!Entry.isWelcome(.modules, hasServer: false, hasInstalledPages: false, isInside: false))
}

/// After 「跳过」, after the last server was signed out, after the last module with a page was removed.
@Test func onceInsideItStaysInside() {
    for selection in serverPages + [module, .home] {
        let page = Entry.page(selection, hasServer: false, pages: [])
        #expect(page == .home)
        #expect(!Entry.isWelcome(page, hasServer: false, hasInstalledPages: false, isInside: true))
    }
}

private final class Builtin: BuiltinPlugin {
    static let manifest = {
        var manifest = PluginManifest(id: "check.builtin", name: "", summary: "", symbol: "", tint: "", enabledByDefault: true)
        manifest.requires = ["pages"]
        return manifest
    }()
    func activate(_ context: PluginContext) async {}
}

/// Known before any module has started.
@MainActor @Test func onlyInstalledModulesThatAreOnBringPages() {
    let nowhere = URL(fileURLWithPath: "/dev/null"), host = PluginHost(startMarker: nowhere)
    func install(_ id: String, _ requires: [String]?, isOn: Bool = true) {
        var manifest = PluginManifest(id: id, name: "", summary: "", symbol: "", tint: "", kind: .script, enabledByDefault: isOn)
        manifest.requires = requires
        host.registerScript(manifest, at: nowhere, receipt: nil)
    }
    host.register(Builtin.self)
    install("check.old", nil)
    install("check.none", ["settings"])
    install("check.off", ["pages"], isOn: false)
    #expect(!host.hasInstalledPages)
    install("check.page", ["pages"])
    #expect(host.hasInstalledPages)
}

@Test func aNewEntryGoesBehindItsDefaultNeighbour() {
    let current = ["home", "a", "b", "new", "modules"]
    #expect(SidebarOrder.shown([], current: current) == current)
    #expect(SidebarOrder.shown(["b", "home", "a", "modules"], current: current) == ["b", "new", "home", "a", "modules"])
}

@Test func aRemovedEntryLeavesNoGapAndComesBackToItsPlace() {
    let saved = ["home", "modules", "a", "b"]
    #expect(SidebarOrder.shown(saved, current: ["home", "b", "modules"]) == ["home", "modules", "b"])
    #expect(SidebarOrder.shown(saved, current: ["home", "a", "b", "modules"]) == saved)
}

@Test func aDraggedEntryTakesTheTargetsPlace() {
    let current = ["home", "a", "b", "modules"]
    #expect(SidebarOrder.moved([], current: current, "home", to: "b") == ["a", "b", "home", "modules"])
    #expect(SidebarOrder.moved([], current: current, "modules", to: "a") == ["home", "modules", "a", "b"])
}

@Test func aMoveKeepsThePlaceOfAnEntryThatIsGone() {
    let order = SidebarOrder.moved(["home", "a", "b", "modules"], current: ["home", "b", "modules"], "modules", to: "home")
    #expect(order == ["modules", "home", "a", "b"])
}
