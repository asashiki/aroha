#if os(macOS)
import Foundation

/// What Aroha remembers between launches. Never leaves the data folder: it holds the keys.
struct AniRssRecord: Codable {
    struct Programs: Codable, Equatable {
        var java: String
        var jar: String
    }

    /// The user asked for it. Everything missing is then installed without asking again.
    var isWanted = false
    /// The user's own ani-rss instead of one from Aroha.
    var address: String?
    var installed: Programs?
    /// What `backup` holds while a new version has yet to prove itself.
    var previous: Programs?
    /// Versions that didn't start here.
    var rejected: [Programs] = []
    /// Folders chosen before. A download that was under way there still has to come along.
    var earlier: [String] = []
    var port = 0
    var controlPort = 0
    var peerPort = 0
    /// nil: the default one.
    var folder: String?
    var key = AniRssRecord.random(32)
    var password = AniRssRecord.random(24)
    /// Names the folder for unfinished downloads.
    var mark: String?
    /// The Mac that made `mark`, see `claimMark`.
    var host: String?
    /// Where the unfinished downloads were last. Not always the folder chosen before: a disk can have been away.
    var used: String?

    /// The data folder may have come from another Mac, which still uses that mark. Both can share a folder on the network.
    func ownsMark(_ host: String?) -> Bool { mark != nil && (self.host == nil || host == nil || self.host == host) }

    /// The mark of this Mac, a new one when there is none yet.
    mutating func claimMark(_ host: String?) -> String {
        let own = ownsMark(host) ? mark : nil
        let mark = own ?? Self.random(4)
        self.mark = mark
        self.host = host ?? self.host
        return mark
    }

    static func random(_ bytes: Int) -> String {
        (0..<bytes).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }
}

/// The data folder. Everything in it belongs to this service, nothing outside it does except the shows.
struct AniRssFiles: Sendable {
    let root: URL

    init(_ root: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        // Programs report their own paths without symlinks.
        guard let real = realpath(root.path, nil) else { throw CocoaError(.fileReadUnknown) }
        defer { free(real) }
        self.root = URL(fileURLWithPath: String(cString: real), isDirectory: true)
    }

    private func at(_ name: String) -> URL { root.appendingPathComponent(name) }
    var java: URL { at("jre") }
    var app: URL { at("app") }
    var jar: URL { at("app/ani-rss.jar") }
    /// Subscriptions, settings and which episodes were fetched.
    var data: URL { at("ani-rss") }
    var downloader: URL { at("transmission") }
    var downloads: URL { at("dl") }
    var backup: URL { at("backup") }
    private var web: URL { at("web") }
    private var record: URL { at("aroha.json") }
    private var list: URL { at("ani-rss/ani.v2.json") }
    private var savedList: URL { at("ani.saved.json") }

    private static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    /// A link itself, not what it points to.
    private static func remove(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) } catch CocoaError.fileNoSuchFile {}
    }

    // MARK: Record

    /// An unreadable one is kept aside. The link to the unfinished downloads still tells the folder and the mark.
    func load() -> AniRssRecord {
        var value = AniRssRecord()
        guard Self.exists(record) else { return value }
        if let data = try? Data(contentsOf: record), let found = try? JSONDecoder().decode(AniRssRecord.self, from: data) { return found }
        Log.warn("ani-rss", "what Aroha remembers was damaged")
        let aside = at("aroha.damaged.json")
        try? Self.remove(aside)
        try? FileManager.default.copyItem(at: record, to: aside)
        guard let path = try? FileManager.default.destinationOfSymbolicLink(atPath: at("unfinished").path) else { return value }
        let place = URL(fileURLWithPath: path, isDirectory: true), name = place.lastPathComponent
        if Self.exists(place), name.hasPrefix(".aroha-") {
            value.folder = place.deletingLastPathComponent().path
            value.used = value.folder
            value.mark = String(name.dropFirst(7))
        }
        return value
    }

    func save(_ value: AniRssRecord) throws { try write(try JSONEncoder().encode(value), to: record) }

    /// Complete or not at all, also after a power cut, and never readable by others.
    private func write(_ data: Data, to file: URL) throws {
        let new = file.appendingPathExtension("new")
        try Self.remove(new)
        guard FileManager.default.createFile(atPath: new.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        let handle = try FileHandle(forWritingTo: new)
        defer { try? handle.close() }
        try handle.write(contentsOf: data)
        if fcntl(handle.fileDescriptor, F_FULLFSYNC) != 0 { try handle.synchronize() }
        guard rename(new.path, file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    /// One Aroha at a time. The lock ends with the process, however it ends. nil: another one has it.
    func lock() -> FileHandle? {
        let descriptor = open(at("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return nil }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            return nil
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    // MARK: Programs

    /// Puts checked files in place, nil: that one stays. Interrupted, it can simply be done again.
    func install(java archive: URL?, jar file: URL?) async throws {
        let new = at("new"), manager = FileManager.default
        try Self.remove(new)
        if let archive {
            let folder = new.appendingPathComponent("jre")
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            guard try await Self.unpack(archive, into: folder) == 0, Self.exists(folder.appendingPathComponent("Contents/Home/bin/java")) else {
                throw AniRssProblem("没能装好，请再试一次")
            }
            try Self.remove(java)
            try manager.moveItem(at: folder, to: java)
        }
        if let file {
            let folder = new.appendingPathComponent("app")
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try manager.copyItem(at: file, to: folder.appendingPathComponent("ani-rss.jar"))
            try Self.remove(app)
            try manager.moveItem(at: folder, to: app)
        }
        try Self.remove(new)
    }

    private static func unpack(_ archive: URL, into folder: URL) async throws -> Int32 {
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xzf", archive.path, "-C", folder.path, "--strip-components", "1"]
        tar.standardInput = FileHandle.nullDevice
        tar.standardOutput = FileHandle.nullDevice
        tar.standardError = FileHandle.nullDevice
        return try await withCheckedThrowingContinuation { done in
            tar.terminationHandler = { done.resume(returning: $0.terminationStatus) }
            do { try tar.run() } catch {
                tar.terminationHandler = nil
                done.resume(throwing: error)
            }
        }
    }

    private var versioned: [String] { ["jre", "app", "ani-rss"] }

    /// The programs with the subscriptions they last worked with. Copies cost nothing on APFS.
    func backUp() throws {
        let new = at("backup.new")
        try Self.remove(new)
        try Self.remove(backup)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        for name in versioned { try FileManager.default.copyItem(at: at(name), to: new.appendingPathComponent(name)) }
        try FileManager.default.moveItem(at: new, to: backup)
    }

    var hasBackup: Bool { Self.exists(backup) }
    var hasPrograms: Bool { Self.exists(java.appendingPathComponent("Contents/Home/bin/java")) && Self.exists(jar) }

    /// Can be repeated until `dropBackup`.
    func restore() throws {
        for name in versioned {
            try Self.remove(at(name))
            try FileManager.default.copyItem(at: backup.appendingPathComponent(name), to: at(name))
        }
    }

    func dropBackup() {
        try? Self.remove(backup)
        try? Self.remove(at("backup.new"))
    }
    func dropDownloads() { try? Self.remove(downloads) }

    /// Leaves the subscriptions, what was fetched and the choice of folder.
    func removePrograms() throws {
        for name in ["jre", "app", "dl", "new", "backup", "backup.new", "web", "tmp", "home", "logs", "unfinished"] { try Self.remove(at(name)) }
    }

    // MARK: Near the shows

    /// Unfinished downloads stay out of sight next to the shows, so that a finished one only has to be renamed. The mark is
    /// random and kept on this Mac only, which makes this folder Aroha's own. Nothing else there is ever deleted or moved.
    /// Each download has a folder in it, named after its task.
    static func unfinished(in folder: URL, _ mark: String) -> URL { folder.appendingPathComponent(".aroha-\(mark)", isDirectory: true) }

    /// Is something of that download still there? It goes when a finished one is moved to the shows, all but the folder
    /// itself and what Finder leaves in it. One that can't be read counts as well.
    static func hasFiles(_ task: String, in place: URL) -> Bool {
        let folder = place.appendingPathComponent(task)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return exists(folder) }
        return names.contains { !$0.hasPrefix(".") }
    }

    /// The downloader knows it by a link, which stays the same when the folder changes. What was begun in an earlier folder
    /// comes along, also to another disk: everything from the one `used` last, from the others what is missing and hasn't
    /// been moved to the shows since. The downloader reads it all before it goes on. Killed at any point, this can simply
    /// be done again.
    ///
    /// `marker` names a file that is only there now. An earlier folder that has it is the same one by another name: a link,
    /// or a network disk that is connected twice.
    func bringUnfinished(to folder: URL, earlier: [String], used: String?, _ mark: String, marker: String) throws {
        let manager = FileManager.default, place = Self.unfinished(in: folder, mark), tasks = tasks, waiting = waiting
        do {
            try manager.createDirectory(at: place, withIntermediateDirectories: true)
            let link = at("unfinished")
            try Self.remove(link)
            try manager.createSymbolicLink(at: link, withDestinationURL: place)
            try Data().write(to: place.appendingPathComponent(marker))
        } catch {
            Log.warn("ani-rss", "no folder for unfinished downloads: \(error)")
            throw Self.closed
        }
        do {
            // What no task goes on with, and a copy that was cut short.
            let own = folder.path == used ? tasks : waiting
            for name in try manager.contentsOfDirectory(atPath: place.path) where name != marker && !own.contains(name.lowercased()) {
                try Self.remove(place.appendingPathComponent(name))
            }
            let others: [String] = earlier.reversed().filter { $0 != used }
            for folder in earlier.filter({ $0 == used }) + others {
                let old = Self.unfinished(in: URL(fileURLWithPath: folder, isDirectory: true), mark)
                guard !Self.exists(old.appendingPathComponent(marker)) else { continue }
                let wanted = folder == used ? tasks : waiting
                for name in (try? manager.contentsOfDirectory(atPath: old.path)) ?? [] where wanted.contains(name.lowercased()) {
                    try Self.bring(old.appendingPathComponent(name), to: place.appendingPathComponent(name), replaces: folder == used)
                }
            }
        } catch {
            Log.warn("ani-rss", "unfinished downloads don't come along: \(error)")
            throw AniRssProblem("没下完的搬不到新文件夹，看看磁盘是不是满了")
        }
    }

    /// Throws only when the new folder can't take more. What can't be read stays where it is.
    private static func bring(_ source: URL, to target: URL, replaces: Bool) throws {
        let manager = FileManager.default, place = target.deletingLastPathComponent(), half = place.appendingPathComponent(".half")
        if exists(target) {
            guard replaces || !hasFiles(target.lastPathComponent, in: place) else { return }
            let aside = place.appendingPathComponent(".aside")
            try manager.moveItem(at: target, to: aside)
            // Gone with it? Then both are the same, and a second connection to that disk doesn't show the marker yet.
            guard exists(source) else { return try manager.moveItem(at: aside, to: target) }
            try remove(aside)
        }
        guard rename(source.path, target.path) != 0 else { return }
        do {
            try manager.copyItem(at: source, to: half)
            try manager.moveItem(at: half, to: target)
        } catch {
            try? remove(half)
            let isFull = (error as? CocoaError)?.code == .fileWriteOutOfSpace || !manager.createFile(atPath: half.path, contents: Data("x".utf8))
            try? remove(half)
            if isFull { throw error }
            Log.warn("ani-rss", "an unfinished download can't be read: \(error)")
        }
    }

    /// To be called once `used` is saved. Returns the folders that are dealt with: not those that aren't connected, and not
    /// those with something that is still needed and couldn't be read.
    func removeEarlier(_ earlier: [String], than folder: URL, _ mark: String, marker: String) -> Set<String> {
        let manager = FileManager.default, place = Self.unfinished(in: folder, mark), waiting = waiting
        defer { try? Self.remove(place.appendingPathComponent(marker)) }
        return Set(earlier.filter { folder in
            guard manager.fileExists(atPath: folder) else { return false }
            let old = Self.unfinished(in: URL(fileURLWithPath: folder, isDirectory: true), mark)
            guard Self.exists(old), !Self.exists(old.appendingPathComponent(marker)) else { return true }
            let names = try? manager.contentsOfDirectory(atPath: old.path)
            let isNeeded = names?.contains { waiting.contains($0.lowercased()) && Self.hasFiles($0, in: old) && !Self.hasFiles($0, in: place) } ?? true
            let isReadOnly = (try? old.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
            if isNeeded, !isReadOnly { return false }
            do { try Self.remove(old) } catch { Log.warn("ani-rss", "an earlier folder for unfinished downloads stays: \(error)") }
            return true
        })
    }

    /// The downloader moves a complete download as soon as it has read it, which can be before it is asked anything. So the
    /// new folder is put into its own notes before it starts. Nothing else in them changes. `aroha_next_name`: it was moving
    /// that one when it was killed, and first looks for it where it was going.
    func redirect(to folder: URL, from earlier: [String]) throws {
        let known: [String] = [folder.path] + earlier
        for file in taskFiles("Resume") {
            guard let (data, values) = Self.resume(file), values[Self.isWaiting] != nil, values["15:aroha_next_name"] == nil, let range = values["11:destination"],
                  let path = String(data: data[range].drop { $0 != UInt8(ascii: ":") }.dropFirst(), encoding: .utf8),
                  // The longest: one folder can lie in another.
                  let old = known.filter({ path.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }), old != folder.path else { continue }
            let new: String = folder.path + path.dropFirst(old.count)
            var changed = data
            changed.replaceSubrange(range, with: Data("\(new.utf8.count):\(new)".utf8))
            try write(changed, to: file)
        }
    }

    static func removeUnfinished(in folders: [URL], _ mark: String) {
        for folder in folders { try? remove(unfinished(in: folder, mark)) }
    }

    /// What there is of one download that nobody goes on with.
    static func removeUnfinished(_ task: String, in folder: URL, _ mark: String) {
        // Without a name it would be the folder of them all.
        guard !task.isEmpty else { return }
        try? remove(unfinished(in: folder, mark).appendingPathComponent(task))
    }

    // MARK: Before every start

    /// Both programs keep settings of their own and rewrite them. What matters here is set again every time, the rest
    /// stays as it is. Returns the number of subscriptions that ani-rss will load.
    @discardableResult
    func configure(_ record: AniRssRecord, folder: URL, proxy: AniRssProxy?, isLoopbackOnly: Bool) throws -> Int {
        let manager = FileManager.default
        // Whatever an earlier run left there.
        try Self.remove(at("tmp"))
        for folder in [data, downloader, at("home"), at("tmp"), at("logs"), web] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        for name in ["daemon.log", "ani-rss.log"] {
            let log = at("logs/" + name)
            if let size = try? manager.attributesOfItem(atPath: log.path)[.size] as? Int, size > 2 << 20 { try Self.remove(log) }
        }
        // ani-rss takes the downloader for dead unless its web page answers.
        try write(Data(), to: web.appendingPathComponent("index.html"))
        let count = repairList()

        let file = data.appendingPathComponent("config.v2.json")
        var settings = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        if settings["login"] == nil {
            // Nobody signs in there. The default would be admin / admin; this is no password's MD5.
            settings["login"] = ["username": "aroha", "password": AniRssRecord.random(16)]
        }
        let host: String = proxy?.host ?? "", port: Int = proxy?.port ?? 8080
        let own: [String: Any] = [
            "apiKey": record.key, "ipWhitelist": false, "limitLoginAttempts": false, "innerIP": false,
            "downloadPathTemplate": "\(folder.path)/${title}/Season ${season}",
            "ovaDownloadPathTemplate": "\(folder.path)/剧场版/${title}",
            "completedPathTemplate": "\(folder.path)/${title}/Season ${season}",
            "completed": false,
            "downloadToolType": "Transmission", "downloadToolHost": "http://127.0.0.1:\(record.controlPort)",
            "downloadToolUsername": "aroha", "downloadToolPassword": record.password,
            // Finished shows are no longer checked, finished tasks leave the list. Their files stay.
            "autoDisabled": true, "delete": true, "awaitStalledUP": true, "deleteStandbyRSSOnly": false,
            // With `delete` and second sources, ani-rss would erase an episode as soon as another release of it appears.
            "standbyRss": false,
            // An episode that is already in the folder isn't fetched again, for example after subscribing once more.
            "rename": true, "fileExist": true,
            "autoTrackersUpdate": false, "configBackup": false, "scrape": false,
            "proxy": proxy != nil, "proxyHost": host, "proxyPort": port, "proxyType": proxy?.isSocks == true ? "SOCKS" : "HTTP",
        ]
        settings.merge(own) { _, new in new }
        if let sites = proxy?.sites { settings["proxyList"] = sites.joined(separator: "\n") }
        try write(try JSONSerialization.data(withJSONObject: settings), to: file)

        let transmission: [String: Any] = [
            "rpc-enabled": true, "rpc-bind-address": "127.0.0.1", "rpc-port": record.controlPort,
            "rpc-authentication-required": true, "rpc-username": "aroha", "rpc-password": record.password,
            "rpc-whitelist-enabled": true, "rpc-whitelist": "127.0.0.1", "rpc-host-whitelist-enabled": true,
            "download-dir": folder.path, "incomplete-dir-enabled": true, "incomplete-dir": at("unfinished").path,
            "rename-partial-files": true, "umask": "022",
            "bind-address-ipv4": isLoopbackOnly ? "127.0.0.1" : "0.0.0.0", "bind-address-ipv6": isLoopbackOnly ? "::1" : "::",
            "peer-port": record.peerPort, "peer-port-random-on-start": false, "port-forwarding-enabled": false,
            "dht-enabled": !isLoopbackOnly, "pex-enabled": !isLoopbackOnly, "utp-enabled": !isLoopbackOnly, "lpd-enabled": false,
            // One that nobody sends for half an hour makes room for the next.
            "download-queue-enabled": true, "download-queue-size": 3, "queue-stalled-enabled": true, "queue-stalled-minutes": 30,
            // Without a limit it would go on uploading for ever.
            "ratio-limit-enabled": true, "ratio-limit": 1.0, "idle-seeding-limit-enabled": true, "idle-seeding-limit": 30,
        ]
        try write(try JSONSerialization.data(withJSONObject: transmission), to: downloader.appendingPathComponent("settings.json"))
        return count
    }

    /// An entry that ani-rss can't show hides the whole list, and a list it can't read keeps it from starting. So the
    /// first goes, and for the second the last good one takes its place. An empty list goes too: ani-rss writes a new
    /// one while loading, which tells `hasList` that it has. Returns how many subscriptions there are.
    private func repairList() -> Int {
        // It writes to a new file and renames it. Killed in between, it leaves that one behind.
        for file in (try? FileManager.default.contentsOfDirectory(at: data, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "tmp" {
            try? FileManager.default.removeItem(at: file)
        }
        let found = Self.shows(list)
        let shows = (found ?? Self.shows(savedList) ?? []).filter { show in
            guard let show = show as? [String: Any] else { return false }
            return show["id"] is String && show["title"] is String
        }
        let isWhole = found?.count == shows.count
        if !isWhole, Self.exists(list) {
            Log.warn("ani-rss", "the list of subscriptions was damaged")
            // A copy, so that there is a list at any moment.
            try? Self.remove(at("ani.damaged.json"))
            try? FileManager.default.copyItem(at: list, to: at("ani.damaged.json"))
        }
        if shows.isEmpty {
            // The saved one first, or it would come back at the next start.
            try? Self.remove(savedList)
            try? Self.remove(list)
        } else if !isWhole, let data = try? JSONSerialization.data(withJSONObject: shows) {
            try? write(data, to: list)
        }
        return shows.count
    }

    var hasList: Bool { Self.exists(list) }

    /// `isLoaded`: ani-rss shows all of it, so this is the one to go back to. If it doesn't, its next change would drop
    /// the rest from the disk; then the list is put aside, unless a longer one already is.
    func keepList(isLoaded: Bool) {
        guard let shows = Self.shows(list), let data = try? Data(contentsOf: list) else { return }
        let file = isLoaded ? savedList : at("ani.differs.json")
        guard isLoaded || shows.count >= Self.shows(file)?.count ?? 0 else { return }
        try? write(data, to: file)
    }

    private static func shows(_ file: URL) -> [Any]? {
        (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [Any] }
    }

    // MARK: Lost tasks

    private func taskFiles(_ folder: String) -> [URL] { Self.files(downloader.appendingPathComponent(folder)) }
    /// Those that the downloader will load.
    var tasks: Set<String> { Set(taskFiles("Torrents").map(Self.hash)) }
    /// Those of them that weren't moved to the shows yet. The downloader notes where the unfinished files are until then.
    private var waiting: Set<String> {
        let files = taskFiles("Resume").filter { Self.resume($0)?.values[Self.isWaiting] != nil }
        return Set(files.map(Self.hash)).intersection(tasks)
    }
    private static let isWaiting = "14:incomplete-dir"

    private func dropTasks(except kept: Set<String>) {
        for file in taskFiles("Torrents") + taskFiles("Resume") where !kept.contains(Self.hash(file)) { try? Self.remove(file) }
    }

    /// Finds episodes that ani-rss believes were fetched although nobody is fetching them. Two ways lead there: a
    /// downloader killed within minutes of getting a task knows neither where it goes nor whose it is, and ani-rss notes
    /// an episode a moment before it hands it over. Forgotten on both sides they are fetched again. One that is in its
    /// folder after all is only noted again. Returns whether there were any.
    @discardableResult
    func forgetLostTasks() -> Bool {
        let tasks = tasks, kept = tasks.intersection(taskFiles("Resume").filter { Self.resume($0) != nil }.map(Self.hash))
        // The last thing it wrote tells when it ended.
        let end = Self.modified(at("logs/ani-rss.log"))
        let lost = notes { note in
            let hash = Self.hash(note)
            guard !kept.contains(hash) else { return false }
            if tasks.contains(hash) { return true }
            let isLate = end.flatMap { end in Self.modified(note).map { $0 > end.addingTimeInterval(-120) } } ?? false
            return isLate && hash.count == 40 && hash.allSatisfy(\.isHexDigit)
        }
        // First the notes: killed in between, the next start finds the rest.
        forget(lost)
        dropTasks(except: kept)
        return !lost.isEmpty || kept != tasks
    }

    /// Takes away tasks that the downloader can't load, such as one damaged by a power cut. They would be missed at every
    /// start. Their episodes are fetched again.
    func dropUnread(loaded: Set<String>) {
        let unread = tasks.subtracting(loaded)
        forget(notes { unread.contains(Self.hash($0)) })
        dropTasks(except: loaded)
    }

    /// What the downloader has noted about a task: a dictionary, and where each value lies in it, by key as written there.
    /// nil: it isn't whole. After a power cut a file can be empty or end anywhere.
    private static func resume(_ file: URL) -> (data: Data, values: [String: Range<Int>])? {
        guard let data = try? Data(contentsOf: file), data.first == UInt8(ascii: "d") else { return nil }
        let bytes = [UInt8](data)
        /// Where the value that begins there ends.
        func end(_ start: Int) -> Int? {
            var at = start, depth = 0
            repeat {
                guard at < bytes.count else { return nil }
                switch bytes[at] {
                case UInt8(ascii: "d"), UInt8(ascii: "l"): depth += 1
                case UInt8(ascii: "e"): depth -= 1
                case UInt8(ascii: "i"):
                    guard let end = bytes[at...].firstIndex(of: UInt8(ascii: "e")) else { return nil }
                    at = end
                default:
                    guard let colon = bytes[at...].firstIndex(of: UInt8(ascii: ":")), let count = Int(String(decoding: bytes[at..<colon], as: UTF8.self)),
                          (0..<bytes.count - colon).contains(count) else { return nil }
                    at = colon + count
                }
                at += 1
            } while depth > 0
            return at
        }
        var at = 1, values: [String: Range<Int>] = [:]
        while at < bytes.count, bytes[at] != UInt8(ascii: "e") {
            guard let key = end(at), let value = end(key) else { return nil }
            values[String(decoding: bytes[at..<key], as: UTF8.self)] = key..<value
            at = value
        }
        return at < bytes.count ? (data, values) : nil
    }

    // MARK: ani-rss's notes

    /// It notes each episode that it has fetched.
    func notes(_ isWanted: (URL) -> Bool) -> [URL] { Self.files(data.appendingPathComponent("torrents")).filter(isWanted) }

    /// The shows of these notes that ani-rss has switched off itself, because it had fetched all of them. It counts what is
    /// noted and what it isn't to fetch. Any other that is off was paused by the user. To be asked before they are forgotten.
    func ended(_ notes: [URL]) -> [String] {
        func show(_ note: URL) -> String { note.deletingLastPathComponent().lastPathComponent }
        let ids = Set(notes.map(show))
        return (Self.shows(list) ?? []).compactMap { entry in
            guard let entry = entry as? [String: Any], let id = entry["id"] as? String, ids.contains(id),
                  let total = entry["totalEpisodeNumber"] as? Int, total > 0 else { return nil }
            let skipped = (entry["notDownload"] as? [Double] ?? []).filter { $0 == $0.rounded() }
            return self.notes { show($0) == id }.count + skipped.count >= total ? id : nil
        }
    }

    /// This one was fetched and leaves the list. A note that is only minutes old would look like one that never got there,
    /// see `forgetLostTasks`.
    func settle(_ task: String) {
        for note in notes({ Self.hash($0) == task }) {
            try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: note.path)
        }
    }

    /// So that it fetches them again. `isRunning`: then it has its list in memory and has to switch the shows on itself.
    func forget(_ notes: [URL], isRunning: Bool = false) {
        guard !notes.isEmpty else { return }
        Log.warn("ani-rss", "\(notes.count) episodes start over")
        let ended = isRunning ? [] : ended(notes)
        if !ended.isEmpty, var shows = Self.shows(list) as? [[String: Any]] {
            for index in shows.indices where ended.contains(shows[index]["id"] as? String ?? "") { shows[index]["enable"] = true }
            if let data = try? JSONSerialization.data(withJSONObject: shows) { try? write(data, to: list) }
        }
        for note in notes { try? Self.remove(note) }
    }

    /// Until when it knows what to call an episode, by task.
    func names() -> [String: Date] {
        var names: [String: Date] = [:]
        for case let entry as [String: Any] in Self.shows(data.appendingPathComponent("cache/rename-cache.json")) ?? [] {
            guard let task = entry["key"] as? String, let time = entry["time"] as? NSNumber else { continue }
            names[task.lowercased()] = Date(timeIntervalSince1970: time.doubleValue / 1000)
        }
        return names
    }

    /// Of a task or a note: both are named after it. AnimeGarden's links have it in base32, and so have the notes of them.
    static func hash(_ file: URL) -> String {
        let name = file.deletingPathExtension().lastPathComponent.lowercased()
        let digits: [Int] = name.utf8.compactMap { "abcdefghijklmnopqrstuvwxyz234567".utf8.map(Int.init).firstIndex(of: Int($0)) }
        guard name.utf8.count == 32, digits.count == 32 else { return name }
        var hash = "", bits = 0, count = 0
        for digit in digits {
            bits = bits << 5 | digit
            count += 5
            while count >= 4 {
                count -= 4
                hash += String(bits >> count, radix: 16)
                bits &= 1 << count - 1
            }
        }
        return hash
    }

    private static func files(_ folder: URL) -> [URL] {
        (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []).filter { !$0.hasDirectoryPath }
    }

    private static func modified(_ file: URL) -> Date? { try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date }

    /// What keeps shows from being written there, nil: nothing. Only the default folder is created: a chosen one that is
    /// missing is on a disk that isn't connected.
    static func problem(with folder: URL, canCreate: Bool) -> AniRssProblem? {
        if canCreate { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
            return AniRssProblem("找不到下载文件夹，看看硬盘是不是没插上")
        }
        return FileManager.default.isWritableFile(atPath: folder.path) ? nil : closed
    }

    private static let closed = AniRssProblem("这个下载文件夹放不了东西，换一个试试")
}
#endif
