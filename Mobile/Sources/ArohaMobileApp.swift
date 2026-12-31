import ArohaCore
import ArohaDesign
import ArohaPages
import ArohaPlayer
import AVFoundation
import SwiftUI

@main
struct ArohaMobileApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var phase

    init() {
        ServerKinds.registerAll()
        ServerManager.shared.load()
        ArtworkPipeline.setUp()
        Actions.say = { Shell.shared.message = $0 }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            // The light appearance isn't designed yet.
            RootView().preferredColorScheme(.dark)
        }
        .onChange(of: phase) {
            switch phase {
            case .active: Task { await PlaybackLauncher.shared.syncWatched() }
            case .background: leave()
            default: break
            }
        }
    }

    /// The system may end the app any time from here on: what was watched has to be written and sent.
    private func leave() {
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        func end() {
            app.endBackgroundTask(task)
            task = .invalid
        }
        task = app.beginBackgroundTask { end() }
        Task {
            await PlayerModel.shared.flushViewingHistory()
            await PlaybackLauncher.shared.flushReports(timeout: .seconds(5))
            end()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Rotation.allowed
    }
}

/// An iPhone shows pages upright and films on their side. An iPad turns as it is held.
@MainActor
enum Rotation {
    static let isFree = UIDevice.current.userInterfaceIdiom == .pad
    fileprivate static var allowed: UIInterfaceOrientationMask = isFree ? .all : .portrait

    static func turn(wide: Bool) {
        guard !isFree else { return }
        allowed = wide ? .landscape : .portrait
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.forEach { $0.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: allowed)) { Log.warn("shell", "turning failed: \($0.localizedDescription)") }
        }
    }
}
