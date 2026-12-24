import CryptoKit
import Foundation
import Network
import os
import Testing
@testable import ArohaCore

/// With the real programs, on this Mac only. Skipped unless `AROHA_ANIRSS_FILES` names a folder with `jre.tar.gz`,
/// `ani-rss.jar` and `transmission-daemon` (from `Resources/transmission`).
private let real = ProcessInfo.processInfo.environment["AROHA_ANIRSS_FILES"].map { URL(fileURLWithPath: $0, isDirectory: true) }

/// Files that aren't Aroha's: content, date and number of the file have to stay.
private final class Others: Sendable {
    private struct Seen {
        var data: Data
        var number: Int
    }
    private let files = OSAllocatedUnfairLock(initialState: [URL: Seen]())
    private let date = Date(timeIntervalSince1970: 1_000_000_000)

    private static func number(_ file: URL) -> Int {
        let number = try? FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber]
        return (number as? NSNumber)?.intValue ?? -1
    }

    /// `size` 0: its own path is the content.
    func add(_ file: URL, size: Int = 0) {
        let data = size == 0 ? Data(file.path.utf8) : Data(repeating: 0x5A, count: size)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        #expect(throws: Never.self) { try data.write(to: file, options: .withoutOverwriting) }
        try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        files.withLock { $0[file] = Seen(data: data, number: Self.number(file)) }
    }

    func has(_ file: URL) -> Bool { files.withLock { $0[file] != nil } }

    func check(_ step: String) {
        for (file, seen) in files.withLock({ $0 }) {
            #expect((try? Data(contentsOf: file)) == seen.data, "\(step): \(file.path)")
            #expect(Self.number(file) == seen.number, "\(step): \(file.path)")
            #expect((try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date == date, "\(step): \(file.path)")
        }
    }
}

/// Hands out the content of downloads, on this Mac only.
private final class Seeds: @unchecked Sendable {
    private struct Seed {
        var data: Data
        /// Nothing from here on is given yet.
        var stop: Int
        /// Called before the last missing byte is sent.
        var atEnd: (@Sendable () -> Void)?
        var given = 0
    }
    // All on this queue.
    private let queue = DispatchQueue(label: "seeds"), listener: NWListener
    private var seeds: [Seed] = [], waiting: [() -> Void] = []

    init() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: queue)
            read(connection, Data())
        }
        listener.start(queue: queue)
        for _ in 0..<200 where (listener.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
    }

    deinit { listener.cancel() }

    /// The torrent for a single file.
    func add(_ name: String, _ data: Data, stop: Int? = nil, atEnd: (@Sendable () -> Void)? = nil) throws -> Data {
        let port = try #require(listener.port?.rawValue), piece = 1 << 16
        let index = queue.sync {
            seeds.append(Seed(data: data, stop: stop ?? data.count, atEnd: atEnd))
            return seeds.count - 1
        }
        let hashes = Data(stride(from: 0, to: data.count, by: piece).flatMap { Insecure.SHA1.hash(data: data[$0..<min($0 + piece, data.count)]) })
        let address = "http://127.0.0.1:\(port)/\(index)"
        var torrent = Data("d4:infod6:lengthi\(data.count)e4:name\(name.utf8.count):\(name)12:piece lengthi\(piece)e6:pieces\(hashes.count):".utf8)
        torrent += hashes
        torrent += Data("7:privatei1ee8:url-list\(address.utf8.count):\(address)e".utf8)
        return torrent
    }

    /// Everything may go on.
    func open() {
        queue.sync {
            for index in seeds.indices { seeds[index].stop = seeds[index].data.count }
            let all = waiting
            waiting = []
            all.forEach { $0() }
        }
    }

    private func read(_ connection: NWConnection, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [self] data, _, _, _ in
            guard let data else { return connection.cancel() }
            let text = before + data
            guard let end = text.range(of: Data("\r\n\r\n".utf8)) else { return read(connection, text) }
            answer(connection, String(decoding: text[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n"))
        }
    }

    /// Less than was asked for is fine, the downloader asks for the rest.
    private func answer(_ connection: NWConnection, _ lines: [String]) {
        let words = lines[0].split(separator: " ")
        guard words.count > 1, let index = Int(words[1].dropFirst()), seeds.indices.contains(index),
              let range = lines.first(where: { $0.lowercased().hasPrefix("range: bytes=") }) else { return connection.cancel() }
        let ends = range.dropFirst(13).split(separator: "-").compactMap { Int($0) }, count = seeds[index].data.count
        let start = ends.first ?? 0, end = min((ends.dropFirst().first ?? count) + 1, count, seeds[index].stop)
        guard start < end else { return waiting.append { [self] in answer(connection, lines) } }
        seeds[index].given += end - start
        if seeds[index].given >= count {
            seeds[index].atEnd?()
            seeds[index].atEnd = nil
        }
        let head = "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes \(start)-\(end - 1)/\(count)\r\nContent-Length: \(end - start)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + seeds[index].data[start..<end], contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() })
    }
}

@MainActor @Suite(.serialized, .enabled(if: real != nil)) struct AniRssRealTests {
    /// `temporaryDirectory` doesn't look at TMPDIR on a Mac.
    private let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("aroha-anirss-real-\(UUID().uuidString)")
    private var root: URL { folder.appendingPathComponent("数据 root") }

    private func options() throws -> AniRssOptions {
        let real = try #require(real)
        var options = AniRssOptions(root: root, shows: folder.appendingPathComponent("番剧"),
                                    helper: real.appendingPathComponent("transmission-daemon"), home: folder.appendingPathComponent("home"))
        options.isLoopbackOnly = true
        options.startDelay = .zero
        options.proxy = { nil }
        options.keys = AniRssKeys(read: { nil }, write: { _ in true })
        return options
    }

    /// As if it had just been downloaded.
    private func put(_ file: URL, as sha256: String) throws {
        let downloads = root.appendingPathComponent("dl")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file, to: downloads.appendingPathComponent(sha256))
    }

    private func installed() async throws -> AniRssService {
        let options = try options(), real = try #require(real)
        try put(real.appendingPathComponent("jre.tar.gz"), as: options.java.sha256)
        try put(real.appendingPathComponent("ani-rss.jar"), as: options.jar.sha256)
        let service = AniRssService(options)
        service.attach()
        service.install()
        try await until(service, .running)
        return service
    }

    private func until(_ service: AniRssService, _ state: AniRssService.State) async throws {
        for _ in 0..<1200 where service.status.state != state { try await Task.sleep(for: .milliseconds(100)) }
        try #require(service.status.state == state, "\(service.status)")
    }

    private var record: AniRssRecord { get throws { try AniRssFiles(root).load() } }
    private var running: [pid_t] { get throws { AniRssPrograms.find(try AniRssFiles(root).root) } }

    private func leave(_ service: AniRssService) async throws {
        await service.uninstall()
        #expect(try running.isEmpty)
        let record = try record
        for port in [record.port, record.controlPort] { #expect(AniRssPrograms.isFree(port, isPeer: false)) }
        #expect(AniRssPrograms.isFree(record.peerPort, isPeer: true))
        try FileManager.default.removeItem(at: folder)
    }

    /// In the order they start: the script, the downloader, ani-rss.
    @Test(arguments: 0...2) func comesBackOnceAndLeavesNothing(_ index: Int) async throws {
        let service = try await installed(), first = try running.sorted()
        #expect(first.count == 3)
        kill(first[index], SIGKILL)
        for _ in 0..<200 where service.status.state == .running { try await Task.sleep(for: .milliseconds(20)) }
        #expect(service.status.state == .starting)
        try await until(service, .running)
        let second = try running.sorted()
        #expect(second.count == 3 && Set(first).isDisjoint(with: second))
        #expect(try JSONSerialization.jsonObject(with: try await service.call("listAni")) is [String: Any])
        // Not over and over.
        kill(second[index], SIGKILL)
        try await until(service, .failed)
        #expect(try running.isEmpty)
        service.restart()
        try await until(service, .running)
        try await leave(service)
    }

    @Test func aVersionThatDoesNotStartIsTakenBack() async throws {
        let service = try await installed()
        service.detach()
        try await until(service, .none)
        let bad = folder.appendingPathComponent("bad.jar"), data = Data(repeating: 7, count: 100_000)
        try data.write(to: bad)
        var options = try options()
        options.jar = AniRssPackage(addresses: ["http://127.0.0.1:1/"], sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), size: 100_000)
        try put(bad, as: options.jar.sha256)
        try put(try #require(real).appendingPathComponent("jre.tar.gz"), as: options.java.sha256)
        let next = AniRssService(options)
        next.attach()
        try await until(next, .running)
        #expect(try record.installed?.jar == AniRssPackage.jar.sha256 && record.previous == nil && record.rejected.count == 1)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("backup").path))
        try await leave(next)
    }

    @Test func onlyOneArohaUsesTheFolder() async throws {
        let service = try await installed(), before = try running
        let other = AniRssService(try options())
        other.attach()
        try await until(other, .failed)
        #expect(try running == before)
        service.detach()
        try await until(service, .none)
        other.restart()
        try await until(other, .running)
        try await leave(other)
    }

    /// The folder of the shows may hold anything. Whatever Aroha didn't make stays as it is, byte for byte and with its date.
    @Test func whatOthersKeepThereStaysAsItIs() async throws {
        let manager = FileManager.default, shows = folder.appendingPathComponent("番剧"), other = folder.appendingPathComponent("另一个")
        let others = Others()
        func put(_ file: URL, _ text: String) throws {
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        for folder in [shows, other] {
            for name in ["没下完.mkv.part", "子文件夹/没下完.part", "测试番/Season 1/测试番 S01E01.mkv.part", "测试番/Season 1/我的.mkv", "测试番/Season 1/封面.jpg",
                         "Season 1/照片.part"] { others.add(folder.appendingPathComponent(name)) }
        }
        func exists(_ file: URL) -> Bool { manager.fileExists(atPath: file.path) }

        let service = try await installed(), mark = try #require(try record.mark)
        let first = AniRssFiles.unfinished(in: shows, mark), second = AniRssFiles.unfinished(in: other, mark)
        others.check("installed")
        try await sameNames(in: shows.appendingPathComponent("同名番/Season 1"), others)

        // A crash that loses a task. What it had begun has the same name as someone else's file.
        let hash = String(repeating: "a", count: 40), begun = first.appendingPathComponent("\(hash)/测试番 S01E01.mkv.part")
        let task = root.appendingPathComponent("transmission/torrents/\(hash).torrent"), note = root.appendingPathComponent("ani-rss/torrents/c/show/\(hash).torrent")
        for file in [begun, task, note] { try put(file, "x") }
        kill(try running.sorted()[1], SIGKILL)
        for _ in 0..<200 where service.status.state == .running { try await Task.sleep(for: .milliseconds(20)) }
        try await until(service, .running)
        #expect(!exists(begun) && !exists(task) && !exists(note))
        others.check("crash")

        service.detach()
        try await until(service, .none)
        var options = try options()
        let bad = folder.appendingPathComponent("bad.jar"), data = Data(repeating: 7, count: 100_000)
        try data.write(to: bad)
        options.jar = AniRssPackage(addresses: ["http://127.0.0.1:1/"], sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), size: 100_000)
        try self.put(bad, as: options.jar.sha256)
        let next = AniRssService(options)
        next.attach()
        try await until(next, .running)
        #expect(try record.rejected.count == 1)
        others.check("version taken back")

        next.setFolder(other)
        try await until(next, .running)
        #expect(!exists(first) && exists(second))
        others.check("another folder")

        await next.uninstall()
        #expect(try running.isEmpty && !exists(second))
        others.check("removed")
        try manager.removeItem(at: folder)
    }

    /// Downloads whose names someone else's files have: there before them, put there half way, and at their last byte.
    private func sameNames(in season: URL, _ others: Others) async throws {
        enum Moment { case before, half, end }
        let small = 1000, large = 3 << 20, size = 1 << 20, record = try record
        let cases: [(name: String, when: Moment, taken: [String: Int])] = [
            ("先短.mkv", .before, ["": small]), ("先长.mkv", .before, ["": large, ".part": small]), ("先半.mkv", .before, [".part": large]),
            ("中短.mkv", .half, ["": small, ".part": large]), ("中长.mkv", .half, ["": large, ".part": small]),
            ("末短.mkv", .end, ["": small, ".part": large]), ("末长.mkv", .end, ["": large]),
        ]
        let seeds = try await Seeds(), downloader = AniRssDownloader(port: record.controlPort, password: record.password)
        // Or it keeps some megabytes in memory before it writes, and these files are smaller.
        _ = try await downloader.call("session_set", ["cache_size_mib": 0])
        func wait(_ test: () async throws -> Bool) async throws {
            for _ in 0..<600 {
                if try await test() { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            Issue.record("waited for a minute")
        }
        var contents: [Data] = []
        for (index, one) in cases.enumerated() {
            let taken = one.taken.map { (season.appendingPathComponent(one.name + $0), $1) }
            let take: @Sendable () -> Void = { for (file, size) in taken { others.add(file, size: size) } }
            let content = Data((0..<size).map { UInt8(truncatingIfNeeded: ($0 &* 31) >> 3 &+ index) })
            contents.append(content)
            if one.when == .before { take() }
            let torrent = try seeds.add(one.name, content, stop: one.when == .half ? size / 2 : nil, atEnd: one.when == .end ? take : nil)
            _ = try await downloader.call("torrent_add", ["metainfo": torrent.base64EncodedString(), "download_dir": season.path, "paused": false])
            if one.when == .half {
                try await wait { try await downloader.items().contains { $0.name == one.name && $0.progress > 0 } }
                take()
            }
        }
        try await Task.sleep(for: .seconds(1))
        others.check("half way")
        seeds.open()
        func ours() throws -> [URL] {
            try FileManager.default.contentsOfDirectory(atPath: season.path).map { season.appendingPathComponent($0) }.filter { !others.has($0) }
        }
        try await wait { try ours().count == cases.count }
        let names = try ours().map(\.lastPathComponent)
        #expect(try Set(ours().map { try Data(contentsOf: $0) }) == Set(contents), "\(names)")
        for one in cases where one.taken[""] != nil { #expect(names.contains(one.name.replacingOccurrences(of: ".mkv", with: " (2).mkv")), "\(names)") }
        let items = try await downloader.items()
        #expect(items.count == cases.count && items.allSatisfy { $0.progress == 1 && !$0.isStuck })
        others.check("same names")
    }
}
