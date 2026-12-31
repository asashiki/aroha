import Foundation
import Testing
@testable import ArohaCore
@testable import ArohaPages
@testable import ArohaPlayer
@testable import ArohaPlugins

/// Films of a library that modules fetch as a whole: they sign in with the film's own server, and nothing of that stays on
/// disk or goes to another one.
@MainActor @Suite(.serialized) struct LibraryDownloadsTests {
    private nonisolated static let login = StreamLogin(user: "me@home", password: "p@:/%#ö word")
    private nonisolated static let right = "Basic " + Data("\(login.user):\(login.password)".utf8).base64EncodedString()
    private nonisolated static let film = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })

    /// A library with one film.
    private final class Shelf: MediaServerClient, @unchecked Sendable {
        let account: ServerAccount
        let url: URL
        private let lock = NSLock()
        private var count = 0
        var asked: Int { lock.withLock { count } }

        init(_ kind: ServerKind, _ url: URL, account address: String) {
            account = ServerAccount(id: "aroha-library-test", kind: kind, name: "test", url: address, userId: "u", userName: nil, tokenRef: nil)
            self.url = url
        }
        var item: MediaItem {
            var item = MediaItem(ref: ItemRef(serverId: account.id, itemId: "0a1b2c3d"), kind: .movie, title: "Film")
            item.container = "mkv"
            return item
        }
        func playbackSource(for item: MediaItem, startPosition: Double?, audioStream: Int?, subtitleStream: Int?) async throws -> PlaybackSource {
            lock.withLock { count += 1 }
            var source = PlaybackSource(item: item, url: url)
            source.headers = ["User-Agent": "Aroha-Test"]
            source.login = url.isFileURL ? nil : login
            return source
        }

        private var no: MediaServerError { .unsupported("test") }
        func item(_ id: String) async throws -> MediaItem { item }
        func search(_ term: String, limit: Int) async throws -> [MediaItem] { [] }
        func items(_ query: ItemQuery) async throws -> ItemPage { throw no }
        func libraries() async throws -> [Library] { throw no }
        func homeSections() async throws -> [HomeSection] { throw no }
        func children(of id: String) async throws -> [MediaItem] { throw no }
        func seasons(seriesId: String) async throws -> [MediaItem] { throw no }
        func episodes(seriesId: String, seasonId: String?) async throws -> [MediaItem] { throw no }
        func nextUp(seriesId: String?) async throws -> [MediaItem] { throw no }
        func similar(to id: String) async throws -> [MediaItem] { throw no }
        func genres(parentId: String?) async throws -> [String] { throw no }
        func imageURL(itemId: String, kind: ImageKind, tag: String?, index: Int, maxWidth: Int?) -> URL? { nil }
        func personImageURL(_ person: Person, maxWidth: Int?) -> URL? { nil }
        func report(_ report: PlaybackReport, source: PlaybackSource, position: Double, paused: Bool) async {}
        func setPlayed(_ itemId: String, _ played: Bool) async throws {}
        func setFavorite(_ itemId: String, _ favorite: Bool) async throws {}
    }

    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-downloads-\(UUID().uuidString)", isDirectory: true)

    private func store(_ shelf: Shelf) -> DownloadsStore {
        let data = ArohaPaths.ensure(folder.appendingPathComponent("data")), files = ArohaPaths.ensure(folder.appendingPathComponent("files"))
        return DownloadsStore(dataFolder: data, folder: { files }) { $0 == shelf.account.id ? shelf : nil }
    }

    private static func dav(_ answer: @escaping @Sendable (LocalWeb.Request) -> LocalWeb.Answer) async throws -> LocalWeb {
        try await LocalWeb {
            guard $0.headers["authorization"] == right else {
                return LocalWeb.Answer(status: 401, headers: ["WWW-Authenticate": "Basic realm=\"r\""])
            }
            return answer($0)
        }
    }

    private func ends(_ store: DownloadsStore, _ state: DownloadRecord.State) async -> Bool {
        await TestRoom.until(20) { store.records.first?.state == state }
    }

    /// Every file but the film itself.
    private func written() throws -> [Data] {
        let all = FileManager.default.enumerator(at: folder.appendingPathComponent("data"), includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return try all.filter { !$0.hasDirectoryPath }.map { try Data(contentsOf: $0) }
    }

    private func isClean(_ data: Data) -> Bool {
        var texts = [String(decoding: data, as: UTF8.self)]
        // Resume data is a property list with archives in it.
        if let list = try? PropertyListSerialization.propertyList(from: data, format: nil) { texts.append("\(list)") }
        let secrets = [Self.login.password, Self.login.user, "p%40", "me%40home", String(Self.right.dropFirst(6))]
        return texts.allSatisfy { text in secrets.allSatisfy { !text.contains($0) } } && secrets.allSatisfy { data.range(of: Data($0.utf8)) == nil }
    }

    // MARK: 离线下载

    @Test func aDownloadSignsIn() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let web = try await Self.dav { .file(Self.film, for: $0) }
        defer { web.stop() }
        let shelf = Shelf(.webdav, URL(string: web.address + "/dav/Film.mkv")!, account: web.address + "/dav"), store = store(shelf)
        store.enqueue(shelf.item)
        #expect(await ends(store, .done), "\(store.records.first?.error ?? "")")
        let record = try #require(store.records.first)
        #expect(try Data(contentsOf: record.fileURL) == Self.film)
        #expect(web.requests.allSatisfy { $0.headers["user-agent"] == "Aroha-Test" })
        #expect(try written().allSatisfy(isClean))

        // The copy plays instead, unless another module already chose one.
        var source = try await shelf.playbackSource(for: shelf.item, startPosition: nil, audioStream: nil, subtitleStream: nil)
        source.item = shelf.item
        var request = PlaybackRequest(url: source.url, title: "Film")
        request.source = source
        #expect(store.local(request)?.url == record.fileURL)
        request.url = URL(fileURLWithPath: "/tmp/other.mkv")
        #expect(store.local(request) == nil)
    }

    @Test func aDownloadElsewhereGetsNoPassword() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let drive = try await LocalWeb { .file(Self.film, for: $0) }
        let target = drive.address.replacingOccurrences(of: "127.0.0.1", with: "localhost") + "/film?sign=abc"
        let web = try await Self.dav { _ in LocalWeb.Answer(status: 302, headers: ["Location": target]) }
        defer { web.stop(); drive.stop() }
        let shelf = Shelf(.webdav, URL(string: web.address + "/Film.mkv")!, account: web.address), store = store(shelf)
        store.enqueue(shelf.item)
        #expect(await ends(store, .done), "\(store.records.first?.error ?? "")")
        #expect(!drive.requests.isEmpty && drive.requests.allSatisfy { $0.headers["authorization"] == nil })
    }

    /// Paused half-way, and the app starts again.
    @Test(arguments: [false, true]) func aPausedDownload(isElsewhere: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let half: @Sendable (LocalWeb.Request) -> LocalWeb.Answer = {
            var answer = LocalWeb.Answer.file(Self.film, for: $0)
            answer.headers["ETag"] = "\"1\""
            answer.stalls = $0.headers["range"] == nil
            return answer
        }
        let drive = try await LocalWeb(half), target = drive.address + "/film?sign=abc"
        let web = try await Self.dav { isElsewhere ? LocalWeb.Answer(status: 302, headers: ["Location": target]) : half($0) }
        defer { web.stop(); drive.stop() }
        let shelf = Shelf(.webdav, URL(string: web.address + "/Film.mkv")!, account: web.address), first = store(shelf)
        first.enqueue(shelf.item)
        // Progress is told twice a second at most, and the first half may be here before the second time.
        #expect(await TestRoom.until(20) { (first.records.first?.received ?? 0) > 0 })
        try await Task.sleep(for: .milliseconds(500))
        let id = try #require(first.records.first?.id)
        first.pause(id)
        let resume = folder.appendingPathComponent("data/resume")
        func saved() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: resume.path)) ?? [] }
        if isElsewhere {
            try await Task.sleep(for: .milliseconds(500))
            #expect(saved().isEmpty)
        } else {
            #expect(await TestRoom.until(5) { !saved().isEmpty })
        }
        let files = try written()
        #expect(!files.isEmpty && files.allSatisfy(isClean))
        #expect(files.allSatisfy { $0.range(of: Data("sign=abc".utf8)) == nil })
        guard !isElsewhere else { return }

        let second = store(shelf), before = shelf.asked
        second.load()
        second.resume(id)
        #expect(await ends(second, .done), "\(second.records.first?.error ?? "")")
        #expect(shelf.asked == before + 1)
        #expect(web.requests.contains { $0.headers["range"] != nil && $0.headers["authorization"] == Self.right })
        #expect(try Data(contentsOf: try #require(second.records.first?.fileURL)) == Self.film)
    }

    /// A share is a folder once it is mounted; what is on this Mac isn't offered.
    @Test func sharesAreCopied() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = ArohaPaths.ensure(folder.appendingPathComponent("share")).appendingPathComponent("Film.mkv")
        try Self.film.write(to: file)
        let shelf = Shelf(.smb, file, account: "smb://nas/media"), store = store(shelf)
        #expect(store.offers(shelf.item))
        store.enqueue(shelf.item)
        #expect(await ends(store, .done), "\(store.records.first?.error ?? "")")
        let copy = try #require(store.records.first?.fileURL)
        #expect(try Data(contentsOf: copy) == Self.film && FileManager.default.fileExists(atPath: file.path))
        var request = PlaybackRequest(url: file, title: "Film")
        request.source = try await shelf.playbackSource(for: shelf.item, startPosition: nil, audioStream: nil, subtitleStream: nil)
        #expect(store.local(request)?.url == copy)

        let own = Shelf(.folder, file, account: folder.path)
        #expect(!self.store(own).offers(own.item))
    }

    // MARK: 预补帧

    @Test func preInterpolationSignsIn() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let work = ArohaPaths.ensure(folder.appendingPathComponent("work"))
        let drive = try await LocalWeb { .file(Self.film, for: $0) }, target = drive.address + "/film"
        let web = try await Self.dav { $0.target == "/moved.mkv" ? LocalWeb.Answer(status: 302, headers: ["Location": target]) : .file(Self.film, for: $0) }
        defer { web.stop(); drive.stop() }
        for path in ["/Film.mkv", "/moved.mkv"] {
            let shelf = Shelf(.webdav, URL(string: web.address + path)!, account: web.address)
            let source = try await shelf.playbackSource(for: shelf.item, startPosition: nil, audioStream: nil, subtitleStream: nil)
            let file = try await PreInterpSource.file(source, in: work) { _ in }
            #expect(try Data(contentsOf: file) == Self.film)
            if path == "/Film.mkv" { #expect(file.lastPathComponent == "source.mkv") }
        }
        #expect(!drive.requests.isEmpty && drive.requests.allSatisfy { $0.headers["authorization"] == nil })

        // Read where it is.
        let file = work.appendingPathComponent("own.mkv")
        let shelf = Shelf(.folder, file, account: folder.path)
        let source = try await shelf.playbackSource(for: shelf.item, startPosition: nil, audioStream: nil, subtitleStream: nil)
        #expect(try await PreInterpSource.file(source, in: work) { _ in } == file)

        // Refused, and given up: both end.
        let closed = try await LocalWeb { _ in LocalWeb.Answer(status: 403) }, stuck = try await LocalWeb { _ in LocalWeb.Answer(body: Self.film, stalls: true) }
        defer { closed.stop(); stuck.stop() }
        await #expect(throws: PreInterpWorker.PipelineError.self) {
            try await PreInterpSource.file(PlaybackSource(item: shelf.item, url: URL(string: closed.address + "/Film.mkv")!), in: work) { _ in }
        }
        let away = PlaybackSource(item: shelf.item, url: URL(string: stuck.address + "/Film.mkv")!)
        let task = Task { try await PreInterpSource.file(away, in: work) { _ in } }
        #expect(await TestRoom.until(5) { !stuck.requests.isEmpty })
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
    }
}
