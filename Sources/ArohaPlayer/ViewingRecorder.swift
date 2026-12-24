import Foundation
import ArohaCore

/// Convert to the small history model *before* plugins replace a source with e.g. a
/// temporary download. Neither the URL, request headers nor the library login are retained.
extension ViewingMedia {
    @MainActor static func playback(_ request: PlaybackRequest) -> ViewingMedia {
        guard let item = request.item else { return .external(request.url) }
        let user = ServerManager.shared.accounts.first { $0.id == item.ref.serverId }?.userId ?? ""
        return .library(item, userID: user)
    }
}

/// Driven by the player's existing position batches. A segment must have both a
/// monotonic elapsed time and an advancing playhead. App focus doesn't affect playback.
@MainActor
final class ViewingRecorder {
    typealias Save = @Sendable ([ViewingSegment]) async throws -> Void

    private struct Sample {
        let position: Double
        let uptime: TimeInterval
        let date: Date
    }

    /// The watch rule was met, once per `begin`. Only continuous playback counts towards it.
    var onWatched: (() -> Void)?

    private var media: ViewingMedia?
    private var sessionID = UUID()
    private var first: Sample?
    private var last: Sample?
    private var rate = 1.0
    private var gate = WatchGate()
    private var write: Task<[ViewingSegment], Never>?
    private let save: Save

    init(save: @escaping Save = ViewingRecorder.persist) {
        self.save = save
    }

    private nonisolated static func persist(_ segments: [ViewingSegment]) async throws {
        try await ViewingHistory.shared.save(segments)
    }

    func begin(_ media: ViewingMedia) {
        finish()
        guard !PlayerModel.isRehearsal else { return }
        self.media = media
        sessionID = UUID()
        gate = WatchGate()
    }

    func sample(position: Double, duration: Double, speed: Double,
                uptime: TimeInterval = ProcessInfo.processInfo.systemUptime, date: Date = Date()) {
        guard media != nil else { return }
        guard position >= 0, position.isFinite, speed.isFinite, speed > 0 else { interrupt(); return }
        if duration.isFinite, duration > 0, media?.duration != duration { media?.duration = duration }
        let point = Sample(position: position, uptime: uptime, date: date)
        if let previous = last {
            let elapsed = uptime - previous.uptime
            let delta = position - previous.position
            // Position batches normally arrive every 250 ms. Don't bridge system
            // sleep, clock corrections, unreported stalls, or out-of-band plugin seeks.
            let continuous = elapsed > 0 && elapsed < 3 && delta > 0
                && abs(date.timeIntervalSince(previous.date) - elapsed) < 1
                && abs(delta / rate - elapsed) <= max(0.35, elapsed * 0.35)
            if continuous {
                last = point
                if gate.played(from: previous.position, to: position, wall: elapsed, duration: media?.duration ?? 0) {
                    complete(at: position)
                    rate = speed
                    onWatched?()
                    return
                }
                if rate == speed, let first, uptime - first.uptime < 30 { return }
            } else if delta == 0, rate == speed, elapsed >= 0, elapsed < 0.5 {
                return
            }
            interrupt()
        }
        rate = speed
        first = point
        last = point
    }

    /// Invalidate the anchor before the UI starts showing an optimistic seek target.
    func interrupt() {
        seal()
        first = nil
        last = nil
    }

    func finish() {
        interrupt()
        media = nil
    }

    /// The credits are about to be skipped. That counts as watched when playback had run into them.
    func skipCredits(from start: Double, at position: Double) {
        guard let media, gate.skippedCredits(start: start, duration: media.duration ?? 0) else { return }
        complete(at: position)
        onWatched?()
    }

    /// False when no played time was open to save.
    @discardableResult
    private func seal(completed: Bool = false) -> Bool {
        guard let media, let first, let last, last.position > first.position else { return false }
        let wall = last.uptime - first.uptime
        enqueue(ViewingSegment(sessionID: sessionID, media: media, start: first.date,
                               end: first.date.addingTimeInterval(wall), wallSeconds: wall,
                               contentSeconds: last.position - first.position, startPosition: first.position,
                               endPosition: last.position, speed: rate, completed: completed))
        return true
    }

    /// Completion belongs to this instant. What follows is a new segment of the same session.
    private func complete(at position: Double) {
        guard let media else { return }
        if !seal(completed: true) {
            // Paused, or right after a checkpoint.
            let now = Date()
            enqueue(ViewingSegment(sessionID: sessionID, media: media, start: now, end: now, wallSeconds: 0,
                                   contentSeconds: 0, startPosition: position, endPosition: position, speed: rate,
                                   completed: true))
        }
        first = last
    }

    /// Keep failed segments in order, retaining their UUIDs for idempotent retries.
    /// No work is scheduled for ordinary progress samples.
    private func enqueue(_ segment: ViewingSegment?) {
        let prior = write
        write = Task.detached(priority: .utility) { [save] in
            var batch = await prior?.value ?? []
            if let segment { batch.append(segment) }
            guard !batch.isEmpty else { return [] }
            do {
                try await save(batch)
                return []
            } catch {
                Log.warn("viewing", "Local viewing history write failed. Retaining segments for retry.")
                return batch
            }
        }
    }

    func flush() async {
        seal()
        first = last
        if let remaining = await write?.value, !remaining.isEmpty {
            enqueue(nil)
            _ = await write?.value
        }
    }
}
