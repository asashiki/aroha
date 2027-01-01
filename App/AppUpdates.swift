import AppKit
import ArohaUI
import Observation
import Sparkle

/// Sparkle owns validation, downloads and installation. All check/update feedback lives in About.
/// A downloaded update waits until the app quits. Only one the user asked for restarts it.
@MainActor @Observable
final class AppUpdates: NSObject, UpdateSettings, SPUUpdaterDelegate, SPUUserDriver {
    static let shared = AppUpdates()
    @ObservationIgnored private lazy var updater = SPUUpdater(
        hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []
    @ObservationIgnored private var cancelHandler: (() -> Void)?
    @ObservationIgnored private var deferred: Task<Void, Never>?
    /// Whether the update under way was asked for.
    @ObservationIgnored private var isAskedFor = false
    private(set) var status: UpdateCheckStatus = .idle
    private var canCheck = false
    private var checks = false

    var available: Bool {
        switch status {
        case .checking, .updating, .waiting: false
        default: canCheck
        }
    }

    var automaticChecks: Bool {
        get { checks }
        set { updater.automaticallyChecksForUpdates = newValue }
    }

    func start() {
        do {
            try updater.start()
        } catch {
            status = .failed(error.localizedDescription)
            return
        }
        refresh()
        observers = [\.canCheckForUpdates, \.automaticallyChecksForUpdates]
            .map { (path: KeyPath<SPUUpdater, Bool>) in
                updater.observe(path, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.refresh() }
                }
            }
    }

    private func refresh() {
        canCheck = updater.canCheckForUpdates
        checks = updater.automaticallyChecksForUpdates
    }

    func check() {
        guard available, updater.canCheckForUpdates else { return }
        updater.checkForUpdates()
    }

    func cancelCheck() {
        cancelHandler?()
        cancelHandler = nil
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: automaticChecks, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        cancelHandler = cancellation
        status = .checking
    }

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        let reason = ((error as NSError).userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber)
            .flatMap { SPUNoUpdateFoundReason(rawValue: $0.int32Value) }
        status = reason == .onLatestVersion ? .current : .noUpdate
        acknowledgement()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        status = .failed(error.localizedDescription)
        acknowledgement()
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        cancelHandler = nil
        guard !item.isInformationOnlyUpdate, item.signingValidationStatus != .failed else {
            status = .noUpdate
            reply(.dismiss)
            return
        }
        isAskedFor = state.userInitiated
        if state.stage == .installing {
            // A resumed install skips showReady(toInstallAndRelaunch:).
            finish(reply)
        } else {
            status = .updating
            reply(.install)
        }
    }

    func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
        status = .updating
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        // Background downloads can fail without calling showUpdaterError.
        if status == .updating || status == .waiting {
            dismissUpdateInstallation()
            status = .failed(error.localizedDescription)
        }
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) { finish(reply) }

    /// Dismissed, the update is installed when the app quits.
    private func finish(_ reply: @escaping (SPUUserUpdateChoice) -> Void) {
        if isAskedFor { return installWhenIdle { reply(.install) } }
        status = .ready
        reply(.dismiss)
    }

    // Automatic downloads bypass SPUUserDriver's update-found and ready callbacks.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock install: @escaping () -> Void) -> Bool {
        status = .ready
        return false
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock install: @escaping () -> Void) -> Bool {
        guard PlayerScreen.isPlaybackActive else { return false }
        installWhenIdle(install)
        return true
    }

    private func installWhenIdle(_ install: @escaping () -> Void) {
        deferred?.cancel()
        status = PlayerScreen.isPlaybackActive ? .waiting : .updating
        deferred = Task { @MainActor in
            while PlayerScreen.isPlaybackActive {
                status = .waiting
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            guard !Task.isCancelled else { return }
            deferred = nil
            status = .updating
            install()
        }
    }

    func dismissUpdateInstallation() {
        cancelHandler = nil
        deferred?.cancel()
        deferred = nil
        switch status {
        case .checking, .updating, .waiting: status = .idle
        default: break
        }
    }

    func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate item: SUAppcastItem) -> Bool { false }
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}
    func showDownloadInitiated(cancellation: @escaping () -> Void) { status = .updating }
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() {}
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showInstallingUpdate(withApplicationTerminated terminated: Bool,
                              retryTerminatingApplication: @escaping () -> Void) {}
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }
}
