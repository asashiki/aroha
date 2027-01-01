import Observation
import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPlayer

private struct PageRefreshKey: EnvironmentKey { static let defaultValue = 0 }
private struct PageCoveredKey: EnvironmentKey { static let defaultValue = false }

public extension EnvironmentValues {
    /// Counts ⌘R. Set by the shell on every sidebar page.
    var pageRefresh: Int {
        get { self[PageRefreshKey.self] }
        set { self[PageRefreshKey.self] = newValue }
    }
    /// The player or a page opened from this one lies on top of it.
    var pageCovered: Bool {
        get { self[PageCoveredKey.self] }
        set { self[PageCoveredKey.self] = newValue }
    }
}

/// One page of a script plugin (`aroha.pages.add`), the same object for as long as the plugin is on.
@MainActor @Observable
final class ScriptPage: Identifiable {
    struct Content { let revision: Int; let parts: [PagePart] }

    /// The script's own id, "week".
    let id: String
    private(set) var content: Content?
    var error: String? { loadError ?? clickError ?? pageError }
    /// From the script's function: stays until that succeeds or the script shows something new.
    private var loadError: String?
    /// From a click or picker handler. A redraw of old data leaves it.
    private var clickError: String?
    /// From a page that was refused or a redraw that threw.
    private var pageError: String?
    /// The `run` during which a page was last refused: its success doesn't clear `pageError`.
    @ObservationIgnored private var refusedRun = 0
    private(set) var isLoading = false
    private(set) var isOpen = false
    /// Room for the content, in steps of 20 so that dragging the window doesn't redraw at every point. 0: not measured.
    private(set) var width = 0.0
    private(set) var scroll: PageScroll?
    /// Outlives `scroll`: a token used again could pass for the old request.
    @ObservationIgnored private var scrolls = 0
    /// The share sheet is up.
    var shared: ShareCard?
    /// Counts ⌘R and 重试, for the pictures that are still missing.
    private(set) var attempt = 0

    /// Calls into the script; nil once the plugin is off.
    @ObservationIgnored private var event: (([Any]) -> Void)?
    @ObservationIgnored private let clicked: () -> Void
    @ObservationIgnored private let left: () -> Void
    /// Of the call whose end counts. Earlier ones may still be running.
    @ObservationIgnored private var run = 0
    /// Coming back quickly puts the new view on screen before the old one has faded out.
    @ObservationIgnored private var viewers = 0
    /// The width that `content` was drawn for.
    @ObservationIgnored private var drawnWidth = 0.0
    @ObservationIgnored private var redraw: Task<Void, Never>?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var update: Task<Void, Never>?
    /// When the next call for news of the service may start.
    @ObservationIgnored private var nextUpdate = ContinuousClock.now
    /// When the next redraw for a new width may start.
    @ObservationIgnored private var nextDraw = ContinuousClock.now

    /// Of a page in a place that never changes its size.
    @ObservationIgnored private let ownWidth: Double?
    /// On each side, between the container and the content.
    @ObservationIgnored private let margin: CGFloat
    /// Coming back within this time doesn't ask the script again.
    @ObservationIgnored private let keeps: Duration
    /// When the script last succeeded.
    @ObservationIgnored private var loadedAt: ContinuousClock.Instant?
    /// JSON of the work that the page is about, in a place that shows one.
    private(set) var work: String?

    /// `left`: the page is no longer shown, so clicks made on it are void.
    init(id: String, width: Double? = nil, margin: CGFloat = PageView.margin, keeps: Duration = .zero, event: @escaping ([Any]) -> Void,
         clicked: @escaping () -> Void, left: @escaping () -> Void) {
        self.id = id; ownWidth = width; self.margin = margin; self.keeps = keeps
        self.event = event; self.clicked = clicked; self.left = left
    }

    // MARK: From the shell

    /// `width`: of the container, margins included.
    func appear(width: CGFloat, work: String? = nil) {
        guard event != nil else { return }
        viewers += 1
        isOpen = true
        _ = measure(width)
        if work != self.work { return turn(to: work) }
        // Also when the redraw for this width was still waiting as the page was left.
        if content != nil, drawnWidth != self.width { draw() }
        if content != nil, let loadedAt, loadedAt.duration(to: .now) < keeps { return }
        start()
    }

    func resize(_ width: CGFloat) {
        guard isOpen, measure(width) else { return }
        if run == 0 { return start() }
        guard redraw == nil, content != nil else { return }
        let wait = ContinuousClock.now.duration(to: nextDraw)
        guard wait > .zero else { return draw() }
        redraw = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self else { return }
            redraw = nil
            draw()
        }
    }

    /// The page is about another work now. What it showed goes at once, and what is still on its way for it is dropped.
    func turn(to work: String?) {
        guard work != self.work else { return }
        self.work = work
        content = nil
        loadError = nil
        clickError = nil
        pageError = nil
        loadedAt = nil
        start()
    }

    func disappear() {
        viewers = max(0, viewers - 1)
        if viewers == 0 { stop() }
    }

    private func stop() {
        guard isOpen else { return }
        isOpen = false
        redraw?.cancel()
        redraw = nil
        refresh?.cancel()
        refresh = nil
        update?.cancel()
        update = nil
        shared = nil
        // Coming back must not scroll again.
        scroll = nil
        left()
    }

    /// ⌘R and 重试.
    func reload() {
        guard isOpen else { return }
        loadError = nil
        clickError = nil
        pageError = nil
        attempt += 1
        start(isRefresh: true)
    }

    /// Something in the app changed that the script may read. Several changes lead to one call, 2 s later.
    func recordsChanged() {
        guard isOpen, refresh == nil else { return }
        refresh = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            refresh = nil
            start()
        }
    }

    /// The program behind the module has news, during a download many times a second. One call a second at most, and the
    /// last state always gets one.
    func serviceChanged() {
        guard isOpen, update == nil else { return }
        let wait = ContinuousClock.now.duration(to: nextUpdate)
        update = Task { [weak self] in
            if wait > .zero { try? await Task.sleep(for: wait) }
            guard !Task.isCancelled, let self else { return }
            update = nil
            nextUpdate = .now + .seconds(1)
            start()
        }
    }

    /// A click, or a choice in a picker. One on a page that has been replaced since doesn't count.
    func send(_ revision: Int, _ index: Int, _ value: String?) {
        guard isOpen, revision == content?.revision else { return }
        clickError = nil
        clicked()
        event?(["call", revision, index] + (value.map { [$0] } ?? []))
    }

    func close() {
        viewers = 0
        stop()
        event = nil
        content = nil
        loadError = nil
        clickError = nil
        pageError = nil
        isLoading = false
    }

    /// false: still the same width as far as the script can tell.
    private func measure(_ container: CGFloat) -> Bool {
        #if os(macOS)
        let step = 20.0
        #else
        // No window to drag, and every point counts on a phone.
        let step = 1.0
        #endif
        let room = ownWidth ?? (Double(container - 2 * margin) / step).rounded(.down) * step
        guard room > 0, room != width else { return false }
        width = room
        return true
    }

    /// `isRefresh`: the user asked for it, so the script should not answer from what it has kept.
    private func start(isRefresh: Bool = false) {
        guard isOpen, width > 0 else { return }
        run += 1
        isLoading = true
        event?(["open", run, isRefresh] + (work.map { [$0] } ?? []))
    }

    private func draw() {
        let clock = ContinuousClock(), begin = clock.now
        event?(["draw"])
        let end = clock.now
        // A slow page gets fewer turns, so the window keeps following the mouse.
        nextDraw = end + max(.milliseconds(50), begin.duration(to: end) * 2)
    }

    // MARK: From the script

    /// Returns what is wrong with the page. What is on screen then stays. `isNew` false: the same data drawn again.
    func show(_ revision: Int, _ json: String, isNew: Bool) -> String? {
        guard event != nil else { return "模块已停用" }
        do {
            content = Content(revision: revision, parts: try PagePart.decode(json))
            drawnWidth = width
            pageError = nil
            if isNew {
                loadError = nil
                clickError = nil
            }
            return nil
        } catch {
            // The script may catch what `page.show` throws. The error is shown all the same.
            pageError = String(error.localizedDescription.prefix(300))
            refusedRun = run
            return error.localizedDescription
        }
    }

    /// `run` nil: a click or picker handler failed. 0: a redraw did.
    func finish(_ problem: String?, run: Int?) {
        guard event != nil else { return }
        let problem = problem.map { String($0.prefix(300)) }
        guard let run else { return clickError = problem }
        guard run != 0 else { return pageError = problem }
        guard run == self.run else { return }
        isLoading = false
        loadError = problem
        guard problem == nil else { return }
        loadedAt = .now
        clickError = nil
        if refusedRun != run { pageError = nil }
    }

    func scroll(to target: String) {
        guard isOpen else { return }
        scrolls += 1
        scroll = PageScroll(target: target, token: scrolls)
    }
}

struct ScriptPageView: View {
    let page: ScriptPage
    let manifest: PluginManifest
    let artwork: ScriptArtwork
    let host: PluginHost
    let usesService: Bool

    @Environment(\.pageRefresh) private var refresh
    @Environment(\.pageCovered) private var isCovered

    var body: some View {
        // Outermost, so that the content can't change the width it is given.
        GeometryReader { space in
            let width = space.size.width - Self.scroller
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear { if !isCovered { open(width) } }
                .onDisappear(perform: leave)
                .onChange(of: isCovered) { _, isCovered in if isCovered { leave() } else { open(width) } }
                .onChange(of: width) { _, width in page.resize(width) }
        }
        .background(PageBackground())
        .environment(\.pageArtwork, artwork)
        .environment(\.pageAttempt, page.attempt)
        .onChange(of: refresh) { page.reload() }
        .background {
            if manifest.access?.isEmpty == false { ScriptRecordChanges(page: page, manifest: manifest, host: host) }
            #if os(macOS)
            if usesService { ServiceConnect(service: host.service) }
            #endif
        }
        .sheet(isPresented: Binding(get: { page.shared != nil }, set: { if !$0 { page.shared = nil } })) {
            if let card = page.shared { ShareSheet(card: card, artwork: artwork) { page.shared = nil } }
        }
    }

    /// The shell may both cover the page and take it off screen. That is one leave and one return.
    @State private var isShown = false

    private func open(_ width: CGFloat) {
        guard !isShown else { return }
        isShown = true
        page.appear(width: width)
    }

    private func leave() {
        guard isShown else { return }
        isShown = false
        page.disappear()
    }

    /// Scroll bars that are always shown take their room from the page.
    private static var scroller: CGFloat {
        #if os(macOS)
        NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        #else
        0
        #endif
    }

    @ViewBuilder private var content: some View {
        if let shown = page.content {
            VStack(spacing: 0) {
                if let error = page.error {
                    ErrorBanner(error) { page.reload() }
                        .padding(.horizontal, PageView.margin)
                        .padding(.top, 14)
                }
                // The revision goes with the parts it was built from: a late click must not reach a newer page.
                PageView(shown.parts, scroll: page.scroll) { page.send(shown.revision, $0, $1) }
            }
        } else if let error = page.error {
            ErrorStateView(error) { page.reload() }
        } else {
            LoadingStateView()
        }
    }
}

/// Asks the script again when something changed that its `access` lets it read.
struct ScriptRecordChanges: View {
    let page: ScriptPage
    let manifest: PluginManifest
    let host: PluginHost

    var body: some View {
        Color.clear
            .task { for await _ in WorkStore.shared.updates() { page.recordsChanged() } }
            .onChange(of: manifest.access?.contains("library") == true ? host.watchlists.flatMap { $0.works() } : []) {
                page.recordsChanged()
            }
            // Files and streams are in the history only. A turn later, so that the page counts as open again.
            .onChange(of: PlayerModel.shared.isActive) { _, isActive in
                if !isActive { Task { page.recordsChanged() } }
            }
    }
}
