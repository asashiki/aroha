import ArohaCore
import ArohaDanmaku
import ArohaDesign
import ArohaPages
import ArohaPlayer
import ArohaPluginSDK
import ArohaTogether
import SwiftUI

@main
struct ArohaMobileApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var phase
    /// The downloads being put away.
    @State private var stopping: Task<Void, Never>?

    init() {
        ServerKinds.registerAll()
        ServerManager.shared.load()
        ArtworkPipeline.setUp()
        Actions.say = { Shell.shared.message = $0 }
        PhoneSound.prepare()
        let danmaku = DanmakuStore.shared, downloads = DownloadsStore.shared, player = PlayerModel.shared
        DanmakuS2T.set(danmaku.simplifiedChinese)
        _ = player.addObserver { danmaku.follow($0) }
        downloads.load()
        _ = player.addRequestRewriter { downloads.local($0) }
        PluginHost.shared.danmaku = danmaku.enabled ? danmaku : nil
        // Before the first page: the bar may begin with one of them.
        PluginHost.shared.register(WatchingModule.self)
        PluginHost.shared.register(TogetherModule.self)
        ScriptPlugins.discover()
        Task { await PluginHost.shared.activateEnabled() }
    }

    var body: some Scene {
        WindowGroup {
            // The light appearance isn't designed yet.
            RootView().preferredColorScheme(.dark).onOpenURL { _ = TogetherRoom.shared.open($0) }
        }
        .onChange(of: phase) {
            switch phase {
            case .active:
                Task { await PlaybackLauncher.shared.syncWatched() }
                Task {
                    await stopping?.value
                    if UIApplication.shared.applicationState == .active { DownloadsStore.shared.startQueued() }
                }
            case .background: leave()
            default: break
            }
        }
    }

    /// The system may end the app any time from here on: what was watched has to be written and sent, and downloads stop
    /// in a way that lets them go on later.
    private func leave() {
        let downloads = DownloadsStore.shared.suspendAll()
        stopping = downloads
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        func end() {
            app.endBackgroundTask(task)
            task = .invalid
        }
        task = app.beginBackgroundTask { end() }
        Task {
            await downloads.value
            await PlayerModel.shared.flushViewingHistory()
            await PlaybackLauncher.shared.flushReports(timeout: .seconds(5))
            end()
        }
    }
}

extension DownloadsStore {
    static let shared = {
        var home = ArohaPaths.pluginData(pluginId)
        // Films can be fetched again, and what is needed to go on with one has its address in it.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? home.setResourceValues(values)
        let files = home.appendingPathComponent("Files", isDirectory: true)
        let store = DownloadsStore(dataFolder: home, folder: { ArohaPaths.ensure(files) })
        store.allowsCellular = UserDefaults.standard.bool(forKey: cellularKey)
        return store
    }()
    static let cellularKey = "downloads.cellular"
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Rotation.allowed
    }
}

/// An iPhone shows pages upright and films on their side. An iPad turns as it is held, and so does a phone that unfolds to
/// the size of one.
@MainActor
enum Rotation {
    static let isPad = UIDevice.current.userInterfaceIdiom == .pad
    private(set) static var isFree = isPad
    private static var isFilm = false
    fileprivate static var allowed: UIInterfaceOrientationMask { isFree ? .all : isFilm ? .landscape : .portrait }

    static func turn(wide: Bool) {
        isFilm = wide
        update()
    }

    static func fit(isWide: Bool) {
        guard !isPad, isFree != isWide else { return }
        isFree = isWide
        update()
    }

    private static func update() {
        guard !isPad else { return }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.forEach { $0.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            guard !isFree else { continue }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: allowed)) { Log.warn("shell", "turning failed: \($0.localizedDescription)") }
        }
    }
}
