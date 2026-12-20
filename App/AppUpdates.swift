import AppKit
import ArohaUI
import Observation
import Sparkle

/// Keep the standard Sparkle installation UI. When an episode is playing, the
/// scheduled alert stays pending until the player really closes (including autoplay).
@MainActor @Observable
final class AppUpdates: NSObject, UpdateSettings, @preconcurrency SPUStandardUserDriverDelegate, SPUUpdaterDelegate {
    static let shared = AppUpdates()
    @ObservationIgnored private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []
    @ObservationIgnored private var pendingReminder = false
    @ObservationIgnored private var resumeInstall: (() -> Void)?
    @ObservationIgnored private var deferred: Task<Void, Never>?
    private(set) var available = false
    private var checks = false
    private var downloads = false

    var automaticChecks: Bool {
        get { checks }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }
    var automaticDownloads: Bool {
        get { downloads }
        set { controller.updater.automaticallyDownloadsUpdates = newValue }
    }

    func start() {
        controller.startUpdater()
        let updater = controller.updater
        observers = [\.canCheckForUpdates, \.automaticallyChecksForUpdates, \.automaticallyDownloadsUpdates]
            .map { (path: KeyPath<SPUUpdater, Bool>) in
                updater.observe(path, options: [.initial, .new]) { [weak self] _, _ in
                    Task { @MainActor in self?.refresh() }
                }
            }
    }

    private func refresh() {
        let updater = controller.updater
        available = updater.canCheckForUpdates
        checks = updater.automaticallyChecksForUpdates
        downloads = updater.automaticallyDownloadsUpdates
    }

    func check() {
        guard controller.updater.canCheckForUpdates else { return }
        pendingReminder = false
        controller.checkForUpdates(nil)
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        !PlayerScreen.isPlaybackActive
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool,
                                                   forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        pendingReminder = true
        deferUntilIdle()
    }

    func standardUserDriverWillFinishUpdateSession() {
        pendingReminder = false
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard PlayerScreen.isPlaybackActive else { return false }
        resumeInstall = installHandler
        deferUntilIdle()
        return true
    }

    private func deferUntilIdle() {
        guard deferred == nil else { return }
        deferred = Task { @MainActor in
            defer { deferred = nil }
            while pendingReminder || resumeInstall != nil {
                try? await Task.sleep(for: .seconds(2))
                guard !PlayerScreen.isPlaybackActive else { continue }
                if let resumeInstall {
                    self.resumeInstall = nil
                    resumeInstall()
                    return
                }
                if pendingReminder && NSApp.isActive { check() }
            }
        }
    }
}
