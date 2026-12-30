import Foundation

/// What was on the screen in the last moments, for whoever asks for a screenshot by voice: by the time that is understood
/// the picture is gone. It only holds on to what was shown anyway; nothing is drawn before somebody wants it.
@MainActor
final class FrameHistory {
    struct Moment {
        let shown: FrameCapture.Shown
        let time: ContinuousClock.Instant
        let load: Int
        let seek: Int
        let position: Double
    }

    static let length = 3.0
    private weak var model: PlayerModel?
    private var moments: [Moment] = []
    private var task: Task<Void, Never>?
    private let screen: @MainActor (MpvEngine) -> FrameCapture.Shown?

    /// `screen`: what is shown right now; a check has no screen and gives its own.
    init(_ model: PlayerModel, screen: @escaping @MainActor (MpvEngine) -> FrameCapture.Shown? = { FrameCapture.shown(displayLayer: $0.surface.renderLayer) }) {
        self.model = model
        self.screen = screen
        task = Task { [weak self] in
            while !Task.isCancelled, let pause = self?.look() { try? await Task.sleep(for: pause) }
        }
    }

    func stop() {
        task?.cancel()
        moments = []
    }

    private func look() -> Duration {
        let now = ContinuousClock.now
        moments.removeAll { $0.time + .seconds(Self.length) < now }
        guard let model, let engine = model.engine, model.session.started, model.isPictureSettled,
              let shown = screen(engine) else { return .milliseconds(250) }
        moments.append(Moment(shown: shown, time: now, load: model.session.loadToken, seek: model.session.seekToken, position: model.livePosition))
        // A picture in 4K takes some 25 MB.
        return .milliseconds(shown.width > 2560 ? 500 : 250)
    }

    /// The picture of `ago` seconds ago. After a jump, not one from before it: that is no longer what the viewer looks at.
    func moment(ago: Double) -> Moment? {
        guard let model else { return nil }
        let wanted = ContinuousClock.now - .seconds(ago)
        let current = moments.filter { $0.load == model.session.loadToken && $0.seek == model.session.seekToken }
        return current.last { $0.time <= wanted } ?? current.first
    }
}
