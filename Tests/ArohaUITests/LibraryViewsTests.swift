import Foundation
import Testing
@testable import ArohaCore
@testable import ArohaUI

/// What `LibraryCenter` would keep, made up.
@MainActor final class MadeUpLibrary {
    var groups: [LibraryGroup]
    var found: [LibrarySubject] = []
    var refuses = false
    private(set) var assigned: [String] = []

    init(_ groups: [LibraryGroup]) { self.groups = groups }

    static func group(_ id: String, _ status: LibraryGroup.Status = .unmatched(.several), episodes: [Int] = [1, 2, 3],
                      candidates: [LibrarySubject] = []) -> LibraryGroup {
        LibraryGroup(id: id, title: id, season: 1, year: nil, episodes: episodes, files: episodes.count, folder: "", status: status, candidates: candidates)
    }

    static func subject(_ id: Int, eps: Int = 12) -> LibrarySubject { LibrarySubject(id: id, name: "s\(id)", nameCN: "", platform: "TV", eps: eps, date: nil) }

    var source: LibraryMatchSource {
        LibraryMatchSource(
            groups: { isOpen, words, start, limit in
                let all = self.groups.filter { (!isOpen || $0.isOpenQuestion) && (words.isEmpty || $0.title.contains(words)) }
                return LibraryGroupPage(groups: Array(all.dropFirst(start).prefix(limit)), total: all.count)
            },
            files: { ["/a/\($0).mkv"] },
            search: { _ in self.found },
            assign: { id, subject, start in
                if self.refuses { throw LibraryFailure.offline }
                self.assigned.append("\(id) \(subject.id) \(start.map(String.init) ?? "-")")
                self.set(id, .assigned(subject: subject.id, title: subject.title))
            },
            keep: { self.set($0, .kept) },
            undo: { self.set($0, .unmatched(.several)) })
    }

    private func set(_ id: String, _ status: LibraryGroup.Status) {
        if let place = groups.firstIndex(where: { $0.id == id }) { groups[place].status = status }
    }
}

@MainActor struct LibraryMatchTests {
    @Test func eachDecisionLeadsToTheNextAndCanBeTakenBack() async throws {
        let library = MadeUpLibrary([MadeUpLibrary.group("a"), MadeUpLibrary.group("b"), MadeUpLibrary.group("c")])
        let model = LibraryMatchModel(library.source)
        await model.reload()
        #expect(model.current == "a" && model.files == ["/a/a.mkv"])

        await model.toggle(model.groups[1])
        await model.assign(model.groups[1], MadeUpLibrary.subject(7))
        #expect(library.assigned == ["b 7 -"])
        #expect(model.groups.map(\.id) == ["a", "c"] && model.current == "c")
        await model.keep(model.groups[1])
        #expect(model.groups.map(\.id) == ["a"] && model.current == "a")
        #expect(model.last?.group == "c")
        await model.undo("c")
        #expect(model.groups.map(\.id) == ["a", "c"] && model.last == nil)

        // One that is refused stays where it is, with the reason.
        library.refuses = true
        await model.assign(model.groups[0], MadeUpLibrary.subject(7))
        #expect(model.problem != nil && model.current == "a" && model.last == nil)
    }

    @Test func aSearchStaysWithItsGroupWhileTheListChanges() async throws {
        let library = MadeUpLibrary([MadeUpLibrary.group("a", candidates: [MadeUpLibrary.subject(1)]), MadeUpLibrary.group("b")])
        let model = LibraryMatchModel(library.source)
        await model.reload()
        library.found = [MadeUpLibrary.subject(5)]
        model.query = "x"
        await model.search()
        #expect(model.choices(model.groups[0]).map(\.id) == [5])
        library.groups.append(MadeUpLibrary.group("c"))
        await model.reload()
        #expect(model.groups.count == 3 && model.query == "x" && model.choices(model.groups[0]).map(\.id) == [5])
        await model.toggle(model.groups[1])
        #expect(model.query == "b" && model.found == nil)
    }

    @Test func theFirstEpisodeIsAskedForOnlyWhenTheNumbersCountOn() async throws {
        let library = MadeUpLibrary([
            MadeUpLibrary.group("later", episodes: [13, 14]), MadeUpLibrary.group("long", episodes: Array(1...24), candidates: [MadeUpLibrary.subject(1)]),
            MadeUpLibrary.group("plain", episodes: Array(1...12), candidates: [MadeUpLibrary.subject(1), MadeUpLibrary.subject(2, eps: 0)]),
        ])
        let model = LibraryMatchModel(library.source)
        await model.reload()
        #expect(model.groups.map(model.asksForStart) == [true, true, false])
        model.start = " 13 "
        await model.assign(model.groups[0], MadeUpLibrary.subject(7))
        #expect(library.assigned == ["later 7 13"])
        #expect(model.start.isEmpty)
    }

    @Test func severalHundredComeInPages() async throws {
        let library = MadeUpLibrary((0..<250).map { MadeUpLibrary.group("g\($0)") })
        let model = LibraryMatchModel(library.source)
        await model.reload()
        #expect(model.groups.count == 100 && model.total == 250)
        await model.rowAppeared("g10")
        #expect(model.groups.count == 100)
        await model.rowAppeared("g95")
        await model.rowAppeared("g195")
        await model.rowAppeared("g249")
        #expect(model.groups.map(\.id) == library.groups.map(\.id))
        // A decision far down doesn't throw the list back to its first page.
        await model.keep(model.groups[200])
        #expect(model.groups.count == 249 && model.current == "g201")
        await model.show(isOpen: false, words: "g24")
        #expect(model.groups.count == 11 && model.current == nil)
    }
}

struct LibrarySourceDraftTests {
    @Test func aFormIsReadyOnceItSaysWhere() {
        #expect(LibrarySourceDraft(.folder).form == nil)
        var share = LibrarySourceDraft(.smb)
        (share.share, share.user) = ("media", "me")
        #expect(share.form == nil)
        // A password may begin or end with a space.
        (share.address, share.password, share.name) = (" nas.local ", " p ", "  ")
        #expect(share.form == .smb(address: "nas.local", share: "media", user: "me", password: " p "))
        #expect(share.alias == nil)
    }

    @Test func editingStartsWithWhatIsSaved() {
        for form in [LibraryEntryForm.folder(URL(fileURLWithPath: "/films")), .smb(address: "nas", share: "media", user: "me", password: ""),
                     .webDAV(address: "https://nas/dav", user: "", password: "")] {
            let draft = LibrarySourceDraft(form, name: "家")
            #expect(draft.form == form && draft.alias == "家")
        }
    }
}

struct LibraryFileTextTests {
    @Test func theFolderSaysWhereWithoutALogin() {
        func rows(_ kind: ServerKind, _ url: String, _ path: String) -> [String] {
            let account = ServerAccount(id: "l", kind: kind, name: "l", url: url, userId: "me", userName: "me", tokenRef: nil)
            return LibraryFileText.rows(path, size: 0, in: account).prefix(2).map(\.1)
        }
        #expect(rows(.folder, "/films", "Heat (1995)/Heat.mkv") == ["Heat.mkv", "/films/Heat (1995)"])
        #expect(rows(.folder, "/films", "Heat.mkv") == ["Heat.mkv", "/films"])
        #expect(rows(.webdav, "https://dav.example.com/a%20b", "电影/Heat/Heat.mkv") == ["Heat.mkv", "电影/Heat"])
        #expect(rows(.smb, "smb://nas.local/my%20films", "Heat.mkv") == ["Heat.mkv", "smb://nas.local/my films"])
    }
}

struct EpisodeNameTests {
    @Test func onlyANameStandsBehindTheNumber() {
        func shown(_ title: String, _ index: Int?) -> String {
            var item = MediaItem(ref: ItemRef(serverId: "s", itemId: "e"), kind: .episode, title: title)
            item.index = index
            return item.numberedName
        }
        #expect(["第 3 集", "第3话", "Episode 3", ""].map { shown($0, 3) } == Array(repeating: "第 3 集", count: 4))
        #expect(shown("旅の始まり", 3) == "3. 旅の始まり")
        // Another number is a name.
        #expect(shown("第 15 集", 3) == "3. 第 15 集" && shown("Episode 3: Return", 3) == "3. Episode 3: Return")
        #expect(shown("第 1–2 集", nil) == "第 1–2 集")
    }
}

@MainActor struct LibraryStoreOrderTests {
    @Test func duplicateCustomOrderEntriesKeepFirstPositionWithoutTrapping() {
        let libs = [
            Library(serverId: "s", itemId: "a", name: "Alpha", collectionType: "tvshows", imageTag: nil),
            Library(serverId: "s", itemId: "b", name: "Beta", collectionType: "movies", imageTag: nil),
            Library(serverId: "s", itemId: "c", name: "Gamma", collectionType: "tvshows", imageTag: nil),
            Library(serverId: "s", itemId: "live", name: "Live", collectionType: "livetv", imageTag: nil),
        ]
        let store = LibraryStore(
            libraries: ["s": libs],
            customOrder: ["s/c", "s/a", "s/c", "s/a"],
            hiddenIds: ["s/b"]
        )
        #expect(store.orderedLibraries(of: "s", includeHidden: false).map(\.itemId) == ["c", "a"])
        #expect(store.orderedLibraries(of: "s", includeHidden: true).map(\.itemId) == ["c", "a", "b"])
    }
}
