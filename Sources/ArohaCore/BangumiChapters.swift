import Foundation

/// One chapter of a Bangumi subject. `ep` counts within the subject, `sort` may run on through the whole show:
/// the first chapter of Frieren's second season is ep 1, sort 29.
public struct BangumiChapter: Hashable, Sendable {
    public var id: Int
    public var ep: Int?
    public var sort: Double?
    /// A main story chapter (type 0), not a special, opening or trailer.
    public var isMain: Bool
    public var aired: Date?

    public init(id: Int, ep: Int?, sort: Double?, isMain: Bool, aired: Date? = nil) {
        self.id = id; self.ep = ep; self.sort = sort; self.isMain = isMain; self.aired = aired
    }
}

public enum BangumiChapters {
    /// The chapter a server's episode number means, nil when unsure.
    /// `seasonStart`: the lowest episode number of that season on the server. `hint`: the chapter id the server reports.
    /// `premiere`, `reachable`: see `isConfirmed`.
    public static func match(number: Int, seasonStart: Int?, hint: Int?, premiere: Date? = nil, reachable: Int? = nil,
                             in chapters: [BangumiChapter]) -> BangumiChapter? {
        let main = chapters.filter(\.isMain)
        if let hint, let exact = main.first(where: { $0.id == hint }) { return exact }
        guard number > 0 else { return nil }
        let byEp = main.filter { $0.ep == number }
        let bySort = main.filter { $0.sort == Double(number) }
        guard byEp.count <= 1, bySort.count <= 1 else { return nil }
        guard let sort = bySort.first else { return byEp.first }
        // A season of 1–24 that Bangumi splits has an episode 13 too, and it isn't the first half's sort 13.
        let isSort = isRunning(seasonStart: seasonStart, in: chapters)
            && isConfirmed(number: number, as: sort, premiere: premiere, reachable: reachable, in: chapters)
        guard let ep = byEp.first else { return isSort ? sort : nil }
        if ep.id == sort.id { return ep }
        // Both readings exist. Only where the season starts tells which one the server uses.
        guard let seasonStart, let firstSort = main.compactMap(\.sort).min() else { return nil }
        if Double(seasonStart) < firstSort { return ep }
        return isSort ? sort : nil
    }

    /// Whether the server's numbers for this season can be `sort` numbers: no episode comes before the subject's first
    /// chapter, or `ep` and `sort` are the same there anyway. `seasonStart` nil: unknown, which proves nothing.
    public static func isRunning(seasonStart: Int?, in chapters: [BangumiChapter]) -> Bool {
        guard let firstSort = chapters.filter(\.isMain).compactMap(\.sort).min() else { return false }
        return seasonStart.map { Double($0) >= firstSort } == true || countsAlike(chapters)
    }

    /// The second proof for a `number` read as the `sort` of `hit`: a library that has only the later files of a season
    /// counted from 1 passes `isRunning` too. The dates decide. Where one is missing, `number` must be beyond what
    /// counting from 1 can reach. `chapters`: the subject the season is linked to; `hit` is in it or in a sequel.
    /// `premiere`: the server's date for the episode. `reachable`: the main chapters of that subject and its sequels
    /// together, nil when unknown.
    public static func isConfirmed(number: Int, as hit: BangumiChapter, premiere: Date?, reachable: Int?,
                                   in chapters: [BangumiChapter]) -> Bool {
        if countsAlike(chapters) { return true }
        return datesAgree(premiere, hit.aired) ?? reachable.map { number > $0 } ?? false
    }

    /// Same broadcast, give or take time zones and early streaming; nil when a date is missing.
    public static func datesAgree(_ premiere: Date?, _ aired: Date?) -> Bool? {
        guard let premiere, let aired else { return nil }
        return abs(premiere.timeIntervalSince(aired)) <= 14 * 86_400
    }

    /// Whether a season on a server is this subject, episode by episode: each number is that `ep`, and no other chapter
    /// is nearer to its date. Not so for a season with both halves of what Bangumi has as two subjects, or without a
    /// chapter 1 that the server keeps with its specials. More than half have to prove it, by a date of their own.
    public static func isSame(season: [(number: Int, premiere: Date?)], in chapters: [BangumiChapter]) -> Bool {
        let main = chapters.filter(\.isMain)
        var proven = 0
        for (number, premiere) in season {
            guard number > 0, let own = main.first(where: { $0.ep == number }) else { return false }
            guard let premiere, let aired = own.aired else { continue }
            let distance = abs(premiere.timeIntervalSince(aired))
            let next = main.filter { $0.id != own.id }.compactMap { $0.aired.map { abs(premiere.timeIntervalSince($0)) } }.min() ?? .infinity
            guard datesAgree(premiere, aired) == true, distance <= next else { return false }
            if distance < next { proven += 1 }
        }
        return proven * 2 > season.count
    }

    /// Whether to stop waiting for the chapter `ep` of a subject that only has `known`. `total`: how many episodes it is
    /// said to have, nil or 0 when unknown. The newest chapters of a running show may be missing for some days, so a
    /// number that can still come gets a month.
    public static func isOutOfReach(ep: Int, known: [Int], total: Int?, waited: TimeInterval) -> Bool {
        if let total, total > 0, ep > max(total, known.max() ?? 0) { return true }
        return waited > 30 * 86_400
    }

    /// `ep` and `sort` are the same count, as in a first season.
    private static func countsAlike(_ chapters: [BangumiChapter]) -> Bool {
        let main = chapters.filter(\.isMain)
        guard let firstSort = main.compactMap(\.sort).min() else { return false }
        return main.allSatisfy { chapter in
            guard let ep = chapter.ep, ep > 0 else { return firstSort <= 1 }
            return chapter.sort == Double(ep)
        }
    }

    /// The `seasonStart` for `match`, from the episode numbers the server has in that season (`season`); nil when they
    /// don't settle what `number` means.
    public static func seasonStart(for number: Int, season: [Int], in chapters: [BangumiChapter]) -> Int? {
        guard let low = season.min(), let high = season.max() else { return nil }
        let counted = chapters.filter(\.isMain).compactMap(\.ep)
        guard counted.contains(number), let count = counted.max() else { return low }
        // `number` can be an `ep` as well. Settled when the season starts at 1 and goes no further than the subject, or
        // starts later and goes past it. Files missing at the start prove nothing.
        return (low == 1) == (high <= count) ? low : nil
    }

    /// For a subject whose `sort` continues an earlier one: the numbers it covers in the running count, and what to
    /// subtract to get `ep`. nil unless every main chapter agrees and `number` is one of them.
    public static func continuation(number: Int, in chapters: [BangumiChapter]) -> (episodes: ClosedRange<Int>, offset: Int)? {
        let main = chapters.filter(\.isMain)
        let numbered = main.compactMap { chapter -> (sort: Int, ep: Int)? in
            guard let sort = chapter.sort, let whole = Int(exactly: sort), let ep = chapter.ep, ep > 0 else { return nil }
            return (whole, ep)
        }
        guard !main.isEmpty, numbered.count == main.count, numbered.contains(where: { $0.sort == number }) else { return nil }
        let offsets = Set(numbered.map { $0.sort - $0.ep }), sorts = Set(numbered.map(\.sort))
        // A gap means the list is not complete: a number in it has no chapter.
        guard offsets.count == 1, let offset = offsets.first, offset > 0, let first = sorts.min(), let last = sorts.max(),
              sorts.count == numbered.count, last - first + 1 == sorts.count else { return nil }
        return (first...last, offset)
    }
}
