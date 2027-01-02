import Foundation
import Observation
import ArohaCore

/// One line as it is drawn.
public struct ChatRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let text: String
    public let isMine: Bool
    public var isSent = true
    /// The author's, 0 when not known.
    public var seat = 0
    /// False for the second and later lines of one person in a row.
    public var showsFace = true

    /// By seat, and by name too because a seat changes hands. My own name may change between lines.
    func follows(_ other: ChatRow) -> Bool { isMine == other.isMine && seat == other.seat && (isMine || name == other.name) }

    public static func rows(_ lines: [WatchParty.ChatLine], members: [WatchParty.Member]) -> [ChatRow] {
        // Only my own lines from before the first welcome have no seat.
        let mine = members.first(where: \.isMe)?.seat ?? 0
        return grouped(lines.map {
            ChatRow(id: $0.id, name: $0.name, text: $0.text, isMine: $0.isMine, isSent: $0.isSent, seat: $0.seat ?? mine)
        })
    }

    public static func grouped(_ rows: [ChatRow]) -> [ChatRow] {
        var rows = rows
        for index in rows.indices { rows[index].showsFace = index == 0 || !rows[index].follows(rows[index - 1]) }
        return rows
    }
}

/// The lines that came in a moment ago, for when the control bar is hidden.
@MainActor @Observable
public final class ChatRecent {
    public static let limit = 6
    public private(set) var ids: Set<String> = []
    @ObservationIgnored private var last: String?
    @ObservationIgnored private let stay: Duration

    public init(stay: Duration = .seconds(6)) { self.stay = stay }

    /// What is there already is not news.
    public func start(after id: String?) { last = id }

    public func note(_ all: [String]) {
        let from = last.flatMap { all.lastIndex(of: $0) }.map { $0 + 1 } ?? 0
        let new = all[from...].suffix(Self.limit)
        last = all.last
        guard !new.isEmpty else { return }
        ids.formUnion(new)
        Task { [weak self, stay] in
            try? await Task.sleep(for: stay)
            self?.ids.subtract(new)
        }
    }
}

/// What was said, and between it what happened in the room.
public enum TogetherLine: Identifiable, Equatable {
    case said(ChatRow), event(TogetherRoom.Event)

    public var id: String {
        switch self {
        case .said(let row): row.id
        case .event(let event): "event:\(event.id)"
        }
    }

    @MainActor public static func all(in room: TogetherRoom) -> [TogetherLine] {
        guard let party = room.party else { return [] }
        return merged(ChatRow.rows(party.chat, members: party.members), room.events)
    }

    /// Events from before the first line that is still there come first.
    static func merged(_ rows: [ChatRow], _ events: [TogetherRoom.Event]) -> [TogetherLine] {
        let ids = Set(rows.map(\.id))
        let after = Dictionary(grouping: events) { event in event.after.flatMap { ids.contains($0) ? $0 : nil } }
        return (after[nil] ?? []).map(TogetherLine.event) + rows.flatMap { [.said($0)] + (after[$0.id] ?? []).map(TogetherLine.event) }
    }
}
