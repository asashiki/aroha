import ArohaCore
import Foundation
import Observation

/// One slot for the current episode. Its clock belongs to playback, not to a visible view.
public enum EpisodeAction: Hashable, Sendable {
    case skip(Marker)
    case next(String?)
}

@MainActor @Observable
final class EpisodeActions {
    var action: EpisodeAction?
    var progress = 0.0
    @ObservationIgnored var advance: (() -> Void)?
    @ObservationIgnored var timer: Task<Void, Never>?
    @ObservationIgnored var skippedToEnd = false
    @ObservationIgnored var dismissed: Set<Marker.Kind> = []
    @ObservationIgnored var providers: [(UUID, PlayerModel.MarkerProvider)] = []
    @ObservationIgnored var requested: [UUID: Set<Marker.Kind>] = [:]
    @ObservationIgnored var supplied: [UUID: [Marker]] = [:]
    @ObservationIgnored var queries: [UUID: Task<Void, Never>] = [:]

    func clear() {
        timer?.cancel()
        timer = nil
        action = nil
        progress = 0
        advance = nil
    }

    func reset() {
        clear()
        queries.values.forEach { $0.cancel() }
        queries = [:]
        supplied = [:]
        requested = [:]
        dismissed = []
        skippedToEnd = false
    }

    /// Explicit catalog boundaries win, then embedded chapters. An API response
    /// can only fill an absent kind and cannot cross another known interval.
    static func resolve(_ local: [Marker], fallback: [Marker], duration: Double) -> [Marker] {
        guard duration > 0, duration.isFinite else { return [] }
        var result: [Marker] = []
        for marker in local + fallback {
            guard marker.kind == .intro || marker.kind == .credits,
                  marker.start.isFinite, marker.end.isFinite, marker.start >= 0,
                  marker.end > marker.start, marker.end <= duration + 0.5,
                  marker.kind != .intro || marker.end < duration - 0.5,
                  !result.contains(where: { $0.kind == marker.kind }) else { continue }
            // If a better source identifies the beginning of the post-credits scene, preserve it.
            let end = local.filter { $0.kind == marker.kind && abs($0.start - marker.start) <= 1
                && $0.end > marker.start && $0.end.isFinite }.map(\.end).min() ?? marker.end
            let bounded = Marker(kind: marker.kind, start: marker.start, end: min(end, marker.end, duration))
            if result.contains(where: { $0.start < bounded.end && $0.end > bounded.start }) { continue }
            result.append(bounded)
        }
        return result
    }
}

public extension PlayerModel {
    typealias MarkerProvider = @MainActor (PlaybackRequest, Double, Set<Marker.Kind>) async -> [Marker]

    @discardableResult
    func addMarkerProvider(_ provider: @escaping MarkerProvider) -> UUID {
        let id = UUID()
        session.actions.providers.append((id, provider))
        if session.started { updateMarker() }
        return id
    }

    func removeMarkerProvider(_ id: UUID) {
        let state = session.actions
        state.providers.removeAll { $0.0 == id }
        state.queries.removeValue(forKey: id)?.cancel()
        state.supplied[id] = nil
        state.requested[id] = nil
        if session.started { updateMarker() }
    }

    var episodeAction: EpisodeAction? { session.actions.action }
    var episodeActionProgress: Double { session.actions.progress }

    /// The viewer's ✕. In a room, cancelling the next episode pauses everyone: it would open all the same otherwise.
    func cancelEpisodeAction() {
        if case .next = episodeAction { steering?.act(.pause) }
        dropEpisodeAction()
    }

    /// Takes the pill away without a word to anybody.
    internal func dropEpisodeAction() {
        if let marker = activeMarker { session.actions.dismissed.insert(marker.kind) }
        activeMarker = nil
        session.actions.clear()
    }

    func performEpisodeAction() {
        let state = session.actions
        switch state.action {
        case .skip(let marker):
            guard marker == activeMarker, marker.start <= position, position < marker.end,
                  session.seekTarget == nil, phase == .playing || phase == .paused,
                  markerEnabled(marker.kind) else { return }
            // Before the seek, so the position it reports already belongs to a watched item.
            if marker.kind == .credits { session.viewing.skipCredits(from: marker.start, at: position) }
            dropEpisodeAction()
            seek(to: marker.end)
            state.skippedToEnd = marker.kind == .credits && marker.end >= duration - 0.5
        case .next:
            guard phase == .ended, let advance = state.advance else { return }
            state.clear()
            advance()
        case nil: break
        }
    }

    /// Called by the visible controls when a setting changes, even while paused.
    func refreshEpisodeActions() {
        if case .next = episodeAction {
            if !Settings.bool(.autoPlayNext, default: true) { dropEpisodeAction() }
        } else if session.started {
            updateMarker()
        }
    }
}

extension PlayerModel {
    private func markerEnabled(_ kind: Marker.Kind) -> Bool {
        switch kind {
        case .intro: Settings.bool(.autoSkipIntro, default: false)
        case .credits: Settings.bool(.autoSkipCredits, default: false)
        default: false
        }
    }

    private func requestMissingMarkers(_ missing: Set<Marker.Kind>, for request: PlaybackRequest) {
        let state = session.actions
        guard !missing.isEmpty, !state.providers.isEmpty else { return }
        let token = session.loadToken
        let runtime = duration
        // Never block the first frame on an external service.
        for (id, provider) in state.providers {
            guard !missing.isSubset(of: state.requested[id] ?? []) else { continue }
            state.requested[id, default: []].formUnion(missing)
            state.queries[id]?.cancel()
            let wanted = missing
            state.queries[id] = Task { @MainActor [weak self] in
                let markers = await provider(request, runtime, wanted)
                guard !Task.isCancelled, let self, token == self.session.loadToken,
                      self.phase != .ended, abs(self.duration - runtime) <= 1 else { return }
                let actions = self.session.actions
                actions.queries[id] = nil
                // A late result must not jump a scene already in progress. Allow OP at
                // zero a short startup grace period, still followed by the full countdown.
                actions.supplied[id, default: []] += markers.filter {
                    wanted.contains($0.kind) && ($0.start > self.position || self.position < 2)
                }
                self.updateMarker()
            }
        }
    }

    func updateMarker() {
        let state = session.actions
        guard let request, session.started, phase == .playing || phase == .paused || phase == .buffering,
              duration > 0, duration.isFinite, !isAudioOnly else { return }
        let enabled = Set([Marker.Kind.intro, .credits].filter(markerEnabled)).subtracting(state.dismissed)
        if enabled.isEmpty && activeMarker == nil { return }
        let native = request.markers + session.chapterMarkers
        let fallback = state.providers.flatMap { state.supplied[$0.0] ?? [] }
        let available = EpisodeActions.resolve(native, fallback: fallback, duration: duration)
        requestMissingMarkers(enabled.subtracting(available.map(\.kind)), for: request)
        let marker = available.first { enabled.contains($0.kind) && position >= $0.start && position < $0.end - 0.5 }
        guard marker != activeMarker else { return }
        state.clear()
        activeMarker = marker
        if let marker { startCountdown(.skip(marker)) }
    }

    func scheduleNext(_ episode: String?, advance: @escaping () -> Void) {
        if session.actions.skippedToEnd {
            session.actions.skippedToEnd = false
            advance()
        } else {
            session.actions.advance = advance
            startCountdown(.next(episode))
        }
    }

    private func startCountdown(_ action: EpisodeAction) {
        let state = session.actions
        state.action = action
        state.timer = Task { @MainActor [weak self] in
            var elapsed = Duration.zero
            var last = ContinuousClock.now
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                guard let self, self.episodeAction == action else { return }
                let now = ContinuousClock.now
                defer { last = now }
                switch action {
                case .skip(let m):
                    guard self.markerEnabled(m.kind) else { self.refreshEpisodeActions(); return }
                    guard self.phase == .playing, !self.isPaused, !self.isBuffering,
                          self.session.seekTarget == nil else { continue }
                case .next:
                    guard self.phase == .ended, Settings.bool(.autoPlayNext, default: true) else {
                        self.dropEpisodeAction()
                        return
                    }
                    // The room stands still, paused or waiting for somebody: so does this.
                    if let party = self.steering, party.position != nil, let state = party.state,
                       state.paused || !state.wait.isEmpty { continue }
                }
                elapsed += min(last.duration(to: now), .milliseconds(100))
                self.session.actions.progress = min(elapsed / .seconds(4), 1)
                if elapsed >= .seconds(4) {
                    self.performEpisodeAction()
                    return
                }
            }
        }
    }
}
