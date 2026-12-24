import Foundation
import ArohaCore

/// What a script may learn from the libraries and the viewing history (`aroha.library`, `aroha.history`), and where a
/// show is (`aroha.open`).
enum ScriptLibrary {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    // MARK: History

    /// The answer as JSON, and where each of its works is, for their pictures.
    static func summary(from: String?, to: String?) async throws -> (json: String, places: [String: [WorkPlace]]) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let start = try from.map { try day($0, calendar) } ?? .distantPast
        // The last day is part of the range. Not every day starts at midnight.
        let end = try to.map { calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: try day($0, calendar))!) } ?? .distantFuture
        guard start < end else { throw Failure("from 不能晚于 to") }

        let history = ViewingHistory.shared
        let summary = try await history.summary(from: start, to: end, timeZone: calendar.timeZone, works: WorkStore.shared.index)
        let first = try await history.firstDate()

        var episodes: [String: Set<String>] = [:]
        for session in summary.sessions.values where session.completed {
            guard let media = summary.media[session.mediaID], media.kind == ItemKind.episode.rawValue,
                  let match = summary.matches[media.id] else { continue }
            episodes[match.work.rawValue, default: []].insert(episode(media, match))
        }
        var places: [String: [WorkPlace]] = [:]
        let groups = Dictionary(grouping: summary.media.values) { summary.matches[$0.id]?.work.rawValue ?? "item:\($0.id)" }
        let works = groups.compactMap { work, group -> (work: String, title: String, minutes: Double, episodes: Int)? in
            let minutes = (summary.byWorkID[work]?.wallSeconds ?? 0) / 60, count = episodes[work]?.count ?? 0
            guard minutes > 0 || count > 0 else { return nil }
            let group = group.sorted { $0.id < $1.id }
            // Until it is saved a work is named after its server, and the id of a server can be its address.
            let isStored = group.contains { summary.matches[$0.id]?.isStored == true }
            let key = isStored ? work : CatalogFiles.hash(Data(work.utf8))
            for media in group {
                guard let place = place(media, summary.matches[media.id]), places[key]?.contains(place) != true else { continue }
                places[key, default: []].append(place)
            }
            let known = summary.works[work]?.title ?? ""
            let title = known.isEmpty ? group.compactMap(\.seriesTitle).min() ?? group.map(\.title).min() ?? "未命名影片" : known
            return (key, title, minutes, count)
        }.sorted { $0.minutes == $1.minutes ? $0.title < $1.title : $0.minutes > $1.minutes }

        let days = summary.byDay.filter { $0.value.wallSeconds > 0 }
        let answer: [String: Any] = [
            "minutes": summary.total.wallSeconds / 60,
            "episodes": episodes.values.reduce(0) { $0 + $1.count },
            "days": days.count,
            "first": first.map { name(calendar.dateComponents([.year, .month, .day], from: $0)) as Any } ?? NSNull(),
            "byDay": Dictionary(uniqueKeysWithValues: days.map { key, time in
                (name(DateComponents(year: key / 10000, month: key / 100 % 100, day: key % 100)), time.wallSeconds / 60)
            }),
            "byHour": (0..<24).map { (summary.byHour[$0]?.wallSeconds ?? 0) / 60 },
            "works": works.prefix(200).map { ["work": $0.work, "title": $0.title, "minutes": $0.minutes, "episodes": $0.episodes] as [String: Any] },
        ]
        return (String(decoding: try JSONSerialization.data(withJSONObject: answer), as: UTF8.self), places)
    }

    private static func name(_ day: DateComponents) -> String {
        String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    private static func day(_ text: String, _ calendar: Calendar) throws -> Date {
        let fields = text.utf8.count == 10 ? text.split(separator: "-", omittingEmptySubsequences: false) : []
        let parts = fields.map { field in field.utf8.allSatisfy { (0x30...0x39).contains($0) } ? Int(field) : nil }
        guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2], year > 0 else { throw Failure("日期要写成 2026-12-01") }
        let date = DateComponents(year: year, month: month, day: day)
        guard text == name(date), date.isValidDate(in: calendar), let start = calendar.date(from: date) else {
            throw Failure("日期要写成 2026-12-01")
        }
        return start
    }

    /// Numbers inside the work: servers can count the same episode as S2E1 and as S1E29.
    private static func episode(_ media: ViewingMedia, _ match: WorkMatch) -> String {
        guard let number = match.episode, match.season != nil || match.subject != nil else { return "item:\(media.id)" }
        return "s\(match.season.map(String.init) ?? "")e\(number)"
    }

    /// Whose picture stands for the work: the season when the work is one season, else the whole show or film.
    private static func place(_ media: ViewingMedia, _ match: WorkMatch?) -> WorkPlace? {
        guard let server = media.serverID, let item = media.seriesItemID ?? media.itemID else { return nil }
        let isSeason = media.seriesItemID != nil && match?.subject != nil && match?.season == nil
        return WorkPlace(server: server, series: item, season: isSeason ? media.season : nil)
    }

    // MARK: Following

    /// The watchlists, then shows from the last 60 days that aren't finished: the number of episodes is known and the
    /// last one was watched. A show whose number nobody knows stays until it hasn't been watched for 60 days.
    @MainActor static func following(_ host: PluginHost) async throws -> [FollowedWork] {
        var seen: Set<Int> = []
        var list = host.watchlists.flatMap { $0.works() }.filter { seen.insert($0.subject).inserted }

        let summary = try await ViewingHistory.shared.summary(from: .now.addingTimeInterval(-60 * 86400), to: .distantFuture,
                                                              works: WorkStore.shared.index)
        struct Show { var last: Date; var title: String; var media: ViewingMedia; var match: WorkMatch; var finished: Set<Int> = [] }
        var shows: [Int: Show] = [:]
        for session in summary.sessions.values {
            guard let media = summary.media[session.mediaID], media.kind == ItemKind.episode.rawValue,
                  let match = summary.matches[media.id], let subject = match.subject, match.season != 0, !seen.contains(subject) else { continue }
            var show = shows[subject] ?? Show(last: .distantPast, title: "", media: media, match: match)
            if session.end > show.last {
                show.last = session.end
                show.title = summary.works[match.work.rawValue]?.title ?? media.seriesTitle ?? media.title
                show.media = media
                show.match = match
            }
            if session.completed, let number = match.episode { show.finished.insert(number) }
            shows[subject] = show
        }
        let counts = await episodes(of: Array(shows.keys), host)
        for (subject, show) in shows.sorted(by: { $0.value.last > $1.value.last }) {
            if let count = counts[subject], isWatched(count, show.media, show.match) ?? show.finished.contains(count) { continue }
            list.append(FollowedWork(subject: subject, title: show.title))
        }
        return list
    }

    /// The latest decision about an episode of the work, asked in the numbers of the season it was watched in.
    private static func isWatched(_ number: Int, _ media: ViewingMedia, _ match: WorkMatch) -> Bool? {
        guard let server = media.serverID, let series = media.seriesItemID, let own = media.episode, let inWork = match.episode else { return nil }
        return WorkStore.shared.isWatched(at: WorkPlace(server: server, series: series, season: media.season), episode: number + own - inWork)
    }

    /// Numbers that arrive within 2 s. The module that knows them asks once and remembers.
    @MainActor private static func episodes(of subjects: [Int], _ host: PluginHost) async -> [Int: Int] {
        let lists = host.watchlists
        guard !subjects.isEmpty, !lists.isEmpty else { return [:] }
        let (answers, reply) = AsyncStream.makeStream(of: (Int, Int?).self)
        for subject in subjects {
            Task {
                var count: Int?
                for list in lists where count == nil { count = await list.episodes(subject) }
                reply.yield((subject, count))
            }
        }
        let timer = Task {
            try? await Task.sleep(for: .seconds(2))
            reply.finish()
        }
        defer { timer.cancel() }
        var counts: [Int: Int] = [:], left = subjects.count
        for await (subject, count) in answers {
            if let count, count > 0 { counts[subject] = count }
            left -= 1
            if left == 0 { break }
        }
        return counts
    }

    // MARK: Watched

    /// The episodes that were watched, by the subject's own numbers, wherever that was. The site the user keeps track on
    /// is asked first; what it answers after 2 s still arrives, and an open page is then refreshed. `linksCopies`: also
    /// find out which seasons on media servers these are. Only for a module that plays downloads: others just read.
    @MainActor static func watched(_ subjects: [Int], _ host: PluginHost, linksCopies: Bool = false) async throws -> [Int: [Int]] {
        guard subjects.count <= 200, subjects.allSatisfy({ $0 > 0 }) else { throw Failure("watched 要一组 Bangumi 条目编号，最多 200 个") }
        let wanted = Set(subjects), lists = host.watchlists
        if !wanted.isEmpty, !lists.isEmpty {
            let (answers, reply) = AsyncStream.makeStream(of: Void.self)
            Task {
                for list in lists {
                    await list.noteWatched(wanted.sorted())
                    if linksCopies { await list.linkCopies(wanted.sorted()) }
                }
                reply.finish()
            }
            let timer = Task {
                try? await Task.sleep(for: .seconds(2))
                reply.finish()
            }
            defer { timer.cancel() }
            for await _ in answers {}
        }
        let found = WorkStore.shared.watchedEpisodes(subjects: wanted)
        return Dictionary(uniqueKeysWithValues: wanted.map { ($0, found[$0]?.sorted() ?? []) })
    }

    // MARK: Opening

    /// Where a Bangumi subject is in the libraries, as far as that can be found out within 4 s.
    @MainActor static func locate(_ subject: Int, _ host: PluginHost) async -> LibraryLocation? {
        await withTaskGroup(of: LibraryLocation?.self) { group in
            group.addTask { await find(subject, host) }
            group.addTask {
                try? await Task.sleep(for: .seconds(4))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    @MainActor private static func find(_ subject: Int, _ host: PluginHost) async -> LibraryLocation? {
        let places = WorkStore.shared.places(subject: subject)
        for account in ServerManager.shared.accounts {
            for place in places where place.server == account.id {
                guard !Task.isCancelled, let client = ServerManager.shared.client(account.id) else { break }
                // The link may be older than the library.
                if let number = place.season {
                    if let season = try? await client.seasons(seriesId: place.series).first(where: { $0.index == number }) {
                        return LibraryLocation(serverId: account.id, itemId: place.series, seasonId: season.ref.itemId)
                    }
                } else if (try? await client.item(place.series)) != nil {
                    return LibraryLocation(serverId: account.id, itemId: place.series)
                }
            }
        }
        for list in host.watchlists where !Task.isCancelled {
            if let found = await list.locate(subject) { return found }
        }
        return nil
    }
}
