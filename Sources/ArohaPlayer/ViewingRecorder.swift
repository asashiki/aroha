import Foundation
import CryptoKit
import ArohaCore

/// Convert to the small history model *before* plugins replace a source with e.g. a
/// temporary download. Neither the URL, request headers nor the library login are retained.
extension ViewingMedia {
    @MainActor static func playback(_ request: PlaybackRequest) -> ViewingMedia {
        if let item = request.item {
            let server = item.ref.serverId
            let user = ServerManager.shared.accounts.first { $0.id == server }?.userId ?? ""
            let scope = ["library", server, user]
            return ViewingMedia(
                id: digest(scope + [item.ref.itemId]), title: label(item.title) ?? "媒体库影片",
                kind: item.kind.rawValue, seriesID: item.seriesId.map { digest(scope + [$0]) },
                seriesTitle: item.seriesTitle.flatMap(label), season: item.parentIndex, episode: item.index,
                genres: item.genres.compactMap(label),
                duration: item.runtime.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            )
        }
        if request.url.isFileURL {
            let url = request.url.standardizedFileURL
            return ViewingMedia(id: digest(["file", url.path]),
                                title: label(url.deletingPathExtension().lastPathComponent) ?? "本地影片",
                                kind: ItemKind.video.rawValue)
        }
        let url = request.url
        return ViewingMedia(id: digest(["stream", url.scheme ?? "", url.host ?? "", url.port.map(String.init) ?? "", url.path]),
                            title: "网络视频", kind: ItemKind.video.rawValue)
    }

    private static func digest(_ parts: [String]) -> String {
        Data(SHA256.hash(data: Data(parts.joined(separator: "\u{0}").utf8))).base64EncodedString()
    }

    private static func label(_ value: String) -> String? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("://"), !text.hasPrefix("/"), !text.hasPrefix("~/"),
              !text.contains("\\"), text.range(of: #"(?i)(bearer\s|(?:key|token|signature|password|auth)\s*=)"#,
                                               options: .regularExpression) == nil else { return nil }
        return text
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

    private var media: ViewingMedia?
    private var sessionID = UUID()
    private var first: Sample?
    private var last: Sample?
    private var rate = 1.0
    private var watched = false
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
        self.media = media
        sessionID = UUID()
        watched = false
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
                watched = true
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
        seal(completed: false)
        first = nil
        last = nil
    }

    func finish(completed: Bool = false) {
        seal(completed: completed && watched)
        first = nil
        last = nil
        media = nil
    }

    private func seal(completed: Bool) {
        guard let media else { return }
        if let first, let last, last.position > first.position {
            let wall = last.uptime - first.uptime
            enqueue(ViewingSegment(sessionID: sessionID, media: media, start: first.date,
                                   end: first.date.addingTimeInterval(wall), wallSeconds: wall,
                                   contentSeconds: last.position - first.position, startPosition: first.position,
                                   endPosition: last.position, speed: rate, completed: completed))
        } else if completed {
            // EOF can follow the last checkpoint or mpv's keep-open pause.
            let now = Date()
            let position = last?.position ?? media.duration ?? 0
            enqueue(ViewingSegment(sessionID: sessionID, media: media, start: now, end: now,
                                   wallSeconds: 0, contentSeconds: 0, startPosition: position,
                                   endPosition: position, speed: rate, completed: true))
        }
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
        seal(completed: false)
        first = last
        if let remaining = await write?.value, !remaining.isEmpty {
            enqueue(nil)
            _ = await write?.value
        }
    }
}
