import AppKit
import SwiftUI
import ArohaCore
import ArohaPlayer

/// The menu and launch preview remain available year round. January opens the
/// year that just ended, even though its automatic invitation window has closed.
struct YearReviewRequest: Equatable {
    enum Source { case automatic, preview, menu }
    let year: Int
    let source: Source
    var receiptKey: String { "yearReview.invitationShown.\(year)" }

    init?(_ source: Source, at date: Date = Date(), zone: TimeZone = .current) {
        if source == .automatic, !YearReview.isSeason(date, timeZone: zone) { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month], from: date)
        guard let year = parts.year else { return nil }
        self.year = parts.month == 1 ? year - 1 : year
        self.source = source
    }

    func accepts(_ review: YearReview) -> Bool {
        review.year == year && !review.isSample && (source != .automatic || review.seconds > 0)
    }
}

@MainActor @Observable
final class YearReviewPresenter {
    struct Presentation: Identifiable {
        let id = UUID()
        let request: YearReviewRequest
        let review: YearReview
    }

    var sheet: Presentation?
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var pending: Task<Void, Never>?
    static var isTerminating = false
    private static var previewPending = ProcessInfo.processInfo.arguments.contains("--preview-year-review")
    private static var lastExplicitView: Date?

    var busy: Bool {
        PlayerModel.shared.isActive || PlaybackLauncher.shared.isResolving || AppState.shared.addingServer
            || PlayerModel.shared.room != nil
    }

    private var foreground: Bool {
        guard !Self.isTerminating, let window else { return false }
        return NSApp.isActive && window.isKeyWindow && window.isVisible && !window.isMiniaturized
            && window.attachedSheet == nil && NSApp.modalWindow == nil && sheet == nil
    }

    func considerInvitation() {
        guard pending == nil, !busy, foreground else { return }
        let source: YearReviewRequest.Source = Self.previewPending ? .preview : .automatic
        guard let request = YearReviewRequest(source) else { return }
        if source == .automatic {
            guard !Settings.defaults.bool(forKey: request.receiptKey) else { return }
            // Dismissing a preview also makes the main window key. Don't follow
            // it with a second invitation, or consume the real December receipt.
            if let last = Self.lastExplicitView, Calendar.current.isDateInToday(last) { return }
        }
        present(request)
    }

    func openFromMenu() {
        guard foreground, let request = YearReviewRequest(.menu) else { return }
        cancel()
        present(request)
    }

    func cancel() {
        pending?.cancel()
        pending = nil
    }

    private func present(_ request: YearReviewRequest) {
        pending = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { pending = nil } }
            do {
                if request.source != .menu {
                    // Give window restoration and consecutive episode loads time to settle.
                    try await Task.sleep(for: .milliseconds(650))
                    guard foreground, !busy else { return }
                }
                await PlayerModel.shared.flushViewingHistory()
                try Task.checkCancellation()
                let review = try await Self.read(year: request.year)
                guard !Task.isCancelled, foreground, request.accepts(review),
                      request == YearReviewRequest(request.source) else { return }
                if request.source != .menu, busy { return }
                if request.source == .automatic, Settings.defaults.bool(forKey: request.receiptKey) { return }
                if request.source == .preview, !Self.previewPending { return }
                sheet = Presentation(request: request, review: review)
            } catch {
                if !Task.isCancelled, request.source != .automatic {
                    AppState.shared.toast("暂时无法读取本机观看记录，请稍后再试")
                }
            }
        }
    }

    private nonisolated static func read(year: Int) async throws -> YearReview {
        let summary = try await ViewingHistory.shared.summary(year: year, works: WorkStore.shared.index)
        return YearReview(year: year, summary: summary)
    }

    func didAppear(_ presentation: Presentation) {
        guard sheet?.id == presentation.id else { return }
        let request = presentation.request
        if request.source == .menu {
            if presentation.review.seconds > 0 { Self.lastExplicitView = Date() }
        } else if busy || Self.isTerminating || !NSApp.isActive || window?.isVisible != true {
            sheet = nil
        } else if request.source == .preview {
            Self.previewPending = false
            if presentation.review.seconds > 0 { Self.lastExplicitView = Date() }
        } else {
            // The receipt belongs to a displayed invitation, never a scheduled read.
            Settings.defaults.set(true, forKey: request.receiptKey)
        }
    }
}

private struct YearReviewFocus: FocusedValueKey {
    typealias Value = YearReviewPresenter
}

extension FocusedValues {
    var yearReviewPresenter: YearReviewPresenter? {
        get { self[YearReviewFocus.self] }
        set { self[YearReviewFocus.self] = newValue }
    }
}

struct YearReviewHost: ViewModifier {
    @Bindable var presenter: YearReviewPresenter

    /// Changes when a server is added, removed or signed in as someone else.
    @MainActor private var accounts: [String] { ServerManager.shared.accounts.map { "\($0.id)/\($0.userId)" } }

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.yearReviewPresenter, presenter)
            .task(id: accounts, priority: .utility) {
                // Launch comes first. Nothing on screen waits for this.
                try? await Task.sleep(for: .seconds(5))
                let clients = ServerManager.shared.allClients
                guard !Task.isCancelled, !clients.isEmpty else { return }
                await HistoryUpgrade.run(clients: clients)
                await PlaybackLauncher.shared.syncWatched()
            }
            .onChange(of: presenter.busy, initial: true) {
                if presenter.busy {
                    presenter.cancel()
                    if presenter.sheet?.request.source != .menu { presenter.sheet = nil }
                } else {
                    presenter.considerInvitation()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                presenter.considerInvitation()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
                if (note.object as? NSWindow) === presenter.window { presenter.considerInvitation() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                presenter.considerInvitation()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
                presenter.considerInvitation()
            }
            .onDisappear { presenter.cancel() }
            .sheet(item: $presenter.sheet) { item in
                YearReviewExperience(review: item.review, startsWithInvitation: item.request.source != .menu) {
                    presenter.sheet = nil
                }
                .frame(width: 840, height: 552)
                .preferredColorScheme(.dark)
                .presentationBackground(.black)
                .onAppear { presenter.didAppear(item) }
            }
    }
}
