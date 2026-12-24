import Foundation

/// A small, read-only projection of the selected year's history. All chart values are wall seconds.
public struct YearReview: Sendable {
    public struct Favorite: Sendable, Equatable {
        public let title: String
        public let seconds: Double
        /// Distinct episodes played, including partial watches. Standalone films have no episodes.
        public let episodes: Int
    }

    public let year: Int
    public let isSample: Bool
    public private(set) var seconds = 0.0
    public private(set) var contentSeconds = 0.0
    public private(set) var days = 0
    /// Completed playback sessions with time in this year. Rewatches count toward this total.
    public private(set) var completed = 0
    public var works: Int { favorites.count }
    public private(set) var firstDay: Int?
    public var peakHour: Int? { hours.max().flatMap { $0 > 0 ? hours.firstIndex(of: $0) : nil } }
    public private(set) var hours = Array(repeating: 0.0, count: 24)
    public private(set) var months = Array(repeating: 0.0, count: 12)
    public private(set) var favorites: [Favorite] = []
    public private(set) var genre: String?
    public private(set) var longestSeconds = 0.0
    public private(set) var longestTitle: String?

    public init(year: Int, summary: ViewingSummary) {
        self.year = year
        isSample = false
        guard summary.total.wallSeconds > 0 else { return }
        seconds = summary.total.wallSeconds
        contentSeconds = summary.total.contentSeconds
        let dates = summary.byDay.compactMap { day, time in
            day / 10000 == year && time.wallSeconds > 0 ? day : nil
        }
        days = dates.count
        firstDay = dates.min()
        hours = (0..<24).map { summary.byHour[$0]?.wallSeconds ?? 0 }
        months = (1...12).map { summary.byMonth[year * 100 + $0]?.wallSeconds ?? 0 }
        let sessions = summary.sessions.values.filter { $0.time.wallSeconds > 0 }
        completed = sessions.count(where: \.completed)
        if let longest = sessions.max(by: { lhs, rhs in
            let a = lhs.time.wallSeconds, b = rhs.time.wallSeconds
            return a == b ? lhs.start > rhs.start : a < b
        }) {
            longestSeconds = longest.time.wallSeconds
            longestTitle = summary.media[longest.mediaID].map { Self.title($0, in: summary) }
        }
        genre = summary.byGenre.filter { $0.value.wallSeconds > 0 && Self.label($0.key) != nil }
            .max { lhs, rhs in
                let a = lhs.value.wallSeconds, b = rhs.value.wallSeconds
                return a == b ? lhs.key > rhs.key : a < b
            }.flatMap { Self.label($0.key) }
        favorites = Self.rank(summary)
    }

    /// One entry per work: the same show on two servers, or before and after a library was rebuilt, counts once.
    private static func rank(_ summary: ViewingSummary) -> [Favorite] {
        let watched = summary.media.values.filter { (summary.byMediaID[$0.id]?.wallSeconds ?? 0) > 0 }
        let groups = Dictionary(grouping: watched) { summary.matches[$0.id]?.work.rawValue ?? "item:\($0.id)" }
        return groups.map { work, group in
            var seconds = 0.0
            var episodes: Set<String> = []
            for media in group {
                seconds += summary.byMediaID[media.id]?.wallSeconds ?? 0
                guard media.kind == "episode" else { continue }
                // Numbers inside the work: servers can count the same episode as S2E1 and as S1E29.
                if let match = summary.matches[media.id], let number = match.episode, match.season != nil || match.subject != nil {
                    episodes.insert("s\(match.season.map(String.init) ?? "")e\(number)")
                } else {
                    episodes.insert("item:\(media.id)")
                }
            }
            let title = label(summary.works[work]?.title) ?? group.compactMap { label($0.seriesTitle) }.min()
                ?? group.map { Self.title($0, in: summary) }.min() ?? "未命名影片"
            return Favorite(title: title, seconds: seconds, episodes: episodes.count)
        }.sorted {
            $0.seconds == $1.seconds ? $0.title < $1.title : $0.seconds > $1.seconds
        }
    }

    private static func title(_ media: ViewingMedia, in summary: ViewingSummary) -> String {
        let work = summary.matches[media.id].flatMap { summary.works[$0.work.rawValue] }
        return label(work?.title) ?? label(media.seriesTitle) ?? label(media.title) ?? "未命名影片"
    }

    private static func label(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              !text.hasPrefix("/"), !text.hasPrefix("~/"), !text.contains("\\"),
              text.range(of: #"(?i)://|www\.|bearer\s|(?:key|token|signature|password|auth)\s*="#,
                         options: .regularExpression) == nil else { return nil }
        return text
    }

    public static func isSeason(_ date: Date, timeZone: TimeZone = .current) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let local = calendar.dateComponents([.month, .day], from: date)
        return local.month == 12 && (25...31).contains(local.day ?? 0)
    }

    /// Fictional data for a labeled preview. No history store is opened.
    public static func sample(year: Int) -> YearReview { YearReview(sampleYear: year) }

    private init(sampleYear: Int) {
        year = sampleYear
        isSample = true
        firstDay = year * 10000 + 103
        days = 118
        completed = 202
        genre = "日常"
        longestTitle = "冬日列车的最后一站"
        longestSeconds = 7_620
        favorites = [
            Favorite(title: "月光下的杂货铺", seconds: 86_400, episodes: 52),
            Favorite(title: "雨停以前，去海边", seconds: 62_100, episodes: 39),
            Favorite(title: "屋顶天文社", seconds: 46_800, episodes: 26),
            Favorite(title: "和小岛一起醒来", seconds: 43_200, episodes: 24),
            Favorite(title: "第十一号车站", seconds: 37_800, episodes: 24),
            Favorite(title: "风吹过银杏街", seconds: 34_200, episodes: 22),
            Favorite(title: "猫与蓝色信箱", seconds: 18_900, episodes: 13),
            Favorite(title: "冬日列车的最后一站", seconds: longestSeconds, episodes: 0)
        ]
        seconds = favorites.reduce(0) { $0 + $1.seconds }
        contentSeconds = seconds * 1.125
        func distribution(_ weights: [Double]) -> [Double] {
            let unit = seconds / weights.reduce(0, +)
            return weights.map { $0 * unit }
        }
        hours = distribution([14, 7, 3, 1, 0, 0, 1, 2, 3, 4, 5, 6, 12, 8, 6, 10, 8, 9, 15, 21, 32, 43, 57, 39])
        months = distribution([8, 6, 4, 9, 5, 7, 13, 11, 6, 9, 10, 12])
    }
}
