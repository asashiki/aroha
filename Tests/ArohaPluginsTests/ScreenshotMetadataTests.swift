import CoreVideo
import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import ArohaCore
@testable import ArohaPlayer

/// What a screenshot file says about the work, and what it must not say.
@MainActor @Suite(.serialized) struct ScreenshotMetadataTests {
    private static let namespace = "https://aroha.win/ns/screenshot/1.0/" as CFString

    private static func field(_ name: String, in file: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(file as CFData, nil),
              let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else { return nil }
        var found: String?
        CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, nil) { _, tag in
            if CGImageMetadataTagCopyNamespace(tag) == namespace, CGImageMetadataTagCopyName(tag) as String? == name {
                found = CGImageMetadataTagCopyValue(tag) as? String
            }
            return true
        }
        return found
    }

    private static func pixels(_ file: Data) throws -> Data {
        let source = try #require(CGImageSourceCreateWithData(file as CFData, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil)?.dataProvider?.data) as Data
    }

    private static func picture() throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for column in 0..<64 {
            context.setFillColor(red: CGFloat(column) / 64, green: 0.3, blue: 0.7, alpha: 1)
            context.fill(CGRect(x: column, y: 0, width: 1, height: 36))
        }
        return try #require(context.makeImage())
    }

    /// An episode that knows everything a server may tell.
    private static func episode() -> PlaybackRequest {
        var item = MediaItem(ref: ItemRef(serverId: "secret-server", itemId: "secret-item"), kind: .episode, title: "旅立ち")
        item.seriesId = "secret-series"
        item.seriesTitle = "葬送的芙莉莲 <&> \"R\""
        item.parentIndex = 1
        item.index = 3
        item.path = "/Volumes/secret-disk/Frieren/03.mkv"
        item.providerIds = ["tmdb": "999999"]
        item.seriesProviderIds = ["tmdb": "209867", "imdb": "tt22248376", "bangumi": "400602", "plex": "secret-guid",
                                  "tvdb": "https://secret-host/9"]
        let url = URL(string: "https://secret-host:8096/Videos/secret-item/stream.mkv?api_key=secret-token")!
        var request = PlaybackRequest(url: url, title: "旅立ち")
        request.headers = ["X-Token": "secret-token"]
        request.source = PlaybackSource(item: item, url: url)
        return request
    }

    /// The way a hardware decoded frame is saved.
    @Test func hardwarePathKeepsThePictureAndSaysWhatItIs() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("shot-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try #require(FrameCapture.write(try Self.picture(), to: file))
        let before = try Data(contentsOf: file)
        let metadata = ScreenshotMetadata(Self.episode(), position: 754.32149, works: WorkStore(fileURL: nil))
        #expect(metadata.embed(in: file))

        let after = try Data(contentsOf: file)
        #expect(try Self.pixels(after) == Self.pixels(before))
        #expect(Self.field("title", in: after) == "葬送的芙莉莲 <&> \"R\"")
        #expect(Self.field("season", in: after) == "1")
        #expect(Self.field("episode", in: after) == "3")
        #expect(Self.field("position", in: after) == "754.321")
        #expect(Self.field("bangumi", in: after) == "400602")
        #expect(Self.field("tmdb", in: after) == "209867")
        #expect(Self.field("imdb", in: after) == "tt22248376")
        #expect(Self.field("tvdb", in: after) == nil)
        #expect(after.range(of: Data("secret".utf8)) == nil)
        #expect(after.range(of: Data("999999".utf8)) == nil)
        // The plain PNG field, for programs that don't read XMP.
        let source = try #require(CGImageSourceCreateWithData(after as CFData, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let png = properties?[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        #expect(png?[kCGImagePropertyPNGTitle] as? String == "葬送的芙莉莲 <&> \"R\"")

        // Written again after an edit: the new one takes the place of the old one.
        let later = ScreenshotMetadata(Self.episode(), position: 800, works: WorkStore(fileURL: nil))
        let again = try #require(later.embedded(in: after))
        #expect(Self.field("position", in: again) == "800.0")
        #expect(again.range(of: Data("754.321".utf8)) == nil)
    }

    /// Real mpv, software decoding: mpv writes the file itself.
    @Test func softwarePathSaysWhatItIs() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shots-\(UUID().uuidString)")
        let before = Settings.defaults.object(forKey: SettingKey.screenshotFolder.rawValue)
        Settings.set(.screenshotFolder, folder.path)
        defer {
            Settings.set(.screenshotFolder, before)
            try? FileManager.default.removeItem(at: folder)
        }
        TestFilms.rehearse()
        let model = PlayerModel()
        model.load(PlaybackRequest(url: try GeneratedSubtitlesTests.film(), title: "[Group] Sousou no Frieren - 03 [WebRip 1080p]"))
        try #require(await TestRoom.until(20) { model.session.started })
        defer { model.stop() }
        model._setPaused(true)
        model.seek(to: 12)
        try #require(await TestRoom.until(5) { abs(model.position - 12) < 1.1 })
        try await Task.sleep(for: .milliseconds(500))
        let position = model.position

        let file = try #require(await model.screenshot(includeSubtitles: false))
        let data = try Data(contentsOf: file)
        #expect(Self.field("title", in: data) == "Sousou no Frieren")
        #expect(Self.field("season", in: data) == "1")
        #expect(Self.field("episode", in: data) == "3")
        #expect(Self.field("position", in: data).flatMap(Double.init).map { abs($0 - position) < 0.01 } == true)
        #expect(data.range(of: Data(folder.path.utf8)) == nil)
        #expect(file.lastPathComponent.hasPrefix("[Group] Sousou no Frieren - 03"))
        #expect(try Self.pixels(data).isEmpty == false)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [file.lastPathComponent])
    }

    @Test func addressesAndPathsAreNoTitle() {
        for title in ["/Users/me/Movies/a.mkv", "~/a.mkv", "https://host/a?token=1", "smb://nas/a", "C:\\films\\a.mkv"] {
            let request = PlaybackRequest(url: URL(fileURLWithPath: "/a.mkv"), title: title)
            #expect(ScreenshotMetadata(request, position: .nan, works: WorkStore(fileURL: nil)).title == "")
            #expect(ScreenshotMetadata(request, position: .nan, works: WorkStore(fileURL: nil)).position == nil)
        }
    }

    /// An ordinary file of the user's: its name says nothing about a work and stays out of the picture.
    @Test func privateFileNameStaysOut() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("shot-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try #require(FrameCapture.write(try Self.picture(), to: file))
        let request = PlaybackRequest(url: URL(fileURLWithPath: "/a/Contract signing - Zhang San.mov"), title: "Contract signing - Zhang San")
        #expect(ScreenshotMetadata(request, position: 65.5, works: WorkStore(fileURL: nil)).embed(in: file))
        let data = try Data(contentsOf: file)
        #expect(Self.field("position", in: data) == "65.5")
        for word in ["Contract", "Zhang", "Title", "dc:title"] { #expect(data.range(of: Data(word.utf8)) == nil, "\(word)") }

        let release = PlaybackRequest(url: URL(fileURLWithPath: "/a.mkv"), title: "Some.Film.2019.1080p.BluRay")
        #expect(ScreenshotMetadata(release, position: 1, works: WorkStore(fileURL: nil)).title == "Some Film")
    }

    /// Bangumi with one anime in it.
    private struct OneShow: LibraryLookup {
        let show = LibrarySubject(id: 400602, name: "葬送のフリーレン", nameCN: "葬送的芙莉莲", platform: "TV", eps: 28, date: "2023-09-29")
        func search(_ words: String) async throws -> [LibrarySubject] { words.contains("芙莉莲") ? [show] : [] }
        func subject(_ id: Int) async throws -> LibrarySubject? { id == show.id ? show : nil }
        func chapters(_ id: Int) async throws -> [BangumiChapter] { [] }
        func sequels(_ id: Int) async throws -> [Int] { [] }
    }

    /// The same for videos in the user's own libraries: what matched no work is only the name of a file or folder.
    @Test func unmatchedLibraryNamesStayOut() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("shot-library-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let root = home.appendingPathComponent("disk")
        for path in ["Contract signing - Zhang San.mov", "Some.Film.2019.1080p.BluRay.mkv", "Zhang San wedding/Season 1/01.mkv",
                     "Zhang San wedding/Season 1/02.mkv", "动漫/葬送的芙莉莲/Season 1/01.mkv", "动漫/葬送的芙莉莲/Season 1/02.mkv"] {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: 9).write(to: file)
        }
        let store = WorkStore(fileURL: nil)
        let account = ServerAccount(id: LibraryIndex.accountPrefix + "1", kind: .folder, name: "disk", url: root.path, userId: "", userName: nil, tokenRef: nil)
        let client = LibraryClient(account: account, files: FolderFiles(folder: root), home: home.appendingPathComponent("library"), store: store,
                                   lookup: OneShow(), downloads: LocalShows(memory: home.appendingPathComponent("none.json"), store: store))
        _ = try await client.scan()
        _ = try await client.matchNew()

        func shot(_ item: MediaItem) throws -> Data {
            var request = PlaybackRequest(url: root.appendingPathComponent("a.mkv"), title: item.title)
            request.source = PlaybackSource(item: item, url: request.url)
            let file = home.appendingPathComponent("\(UUID().uuidString).png")
            try #require(FrameCapture.write(try Self.picture(), to: file))
            try #require(ScreenshotMetadata(request, position: 65.5, works: store).embed(in: file))
            return try Data(contentsOf: file)
        }
        let films = try await client.items(ItemQuery(parentId: "films", kinds: [.movie])).items
        let shows = try await client.items(ItemQuery(kinds: [.series])).items
        func episode(of name: String) async throws -> MediaItem {
            let show = try #require(shows.first { $0.title == name }, "\(shows.map(\.title))")
            return try #require(try await client.episodes(seriesId: show.ref.itemId, seasonId: nil).first)
        }

        let film = try #require(films.first { $0.title.contains("Contract") }, "\(films.map(\.title))")
        let wedding = try await episode(of: "Zhang San wedding")
        for item in [film, wedding] {
            let data = try shot(item)
            #expect(Self.field("position", in: data) == "65.5")
            for word in ["Contract", "Zhang", "wedding", "Title", "dc:title"] { #expect(data.range(of: Data(word.utf8)) == nil, "\(word)") }
        }
        #expect(Self.field("episode", in: try shot(wedding)) == "1")

        let release = try #require(films.first { $0.title.contains("Some") }, "\(films.map(\.title))")
        #expect(Self.field("title", in: try shot(release)) == "Some Film")
        // Matched: named, although the file is only called 01.
        let matched = try await episode(of: "葬送的芙莉莲")
        #expect(Self.field("title", in: try shot(matched)) == "葬送的芙莉莲")

        // Saved before libraries said where a title is from: it still reads, and tells nothing.
        var saved = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(wedding)) as? [String: Any])
        saved["workTitle"] = nil
        let old = try JSONDecoder().decode(MediaItem.self, from: JSONSerialization.data(withJSONObject: saved))
        #expect(try shot(old).range(of: Data("Zhang".utf8)) == nil)
    }

    /// Half a minute, one picture a second, each a little brighter: the picture says which second it is.
    private static func brightening() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-screenshot-test-seconds.y4m")
        guard !FileManager.default.fileExists(atPath: url.path) else { return url }
        let width = 320, height = 180
        var data = Data("YUV4MPEG2 W\(width) H\(height) F1:1 Ip A1:1 C420jpeg\n".utf8)
        for second in 0..<30 {
            data += Data("FRAME\n".utf8) + Data(repeating: UInt8(40 + 6 * second), count: width * height)
            data += Data(repeating: 128, count: width * height / 2)
        }
        try data.write(to: url)
        return url
    }

    private static func brightness(_ file: Data) throws -> Int {
        let source = try #require(CGImageSourceCreateWithData(file as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Int(pixel[0])
    }

    @Test func positionBelongsToThePictureDuringASeek() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shots-\(UUID().uuidString)")
        let before = Settings.defaults.object(forKey: SettingKey.screenshotFolder.rawValue)
        Settings.set(.screenshotFolder, folder.path)
        defer {
            Settings.set(.screenshotFolder, before)
            try? FileManager.default.removeItem(at: folder)
        }
        let model = try await GeneratedSubtitlesTests.playing(try Self.brightening())
        defer { model.stop() }
        func shot() async throws -> Data { try Data(contentsOf: try #require(await model.screenshot(includeSubtitles: false))) }

        model.seek(to: 4)
        let early = try await shot()
        #expect(Self.field("position", in: early) == "4.0")
        // No wait in between: the player still shows second 4 when this is asked for.
        model.seek(to: 24)
        let late = try await shot()
        #expect(Self.field("position", in: late) == "24.0")
        #expect(try Self.brightness(late) > Self.brightness(early) + 60)

        // Nothing under way: no waiting.
        try await Task.sleep(for: .milliseconds(200))
        let start = ContinuousClock.now
        let place = await model.placeForScreenshot()
        #expect(start.duration(to: .now) < .milliseconds(10))
        #expect(model.confirmed(place) == 24)
        // A seek that begins while the picture is being taken.
        model.seek(to: 10)
        #expect(model.confirmed(place) == nil)

        // One that never arrives: the picture is saved, without a position.
        try #require(await TestRoom.until(5) { model.session.seekTarget == nil })
        model.session.seekTarget = 28
        let stuck = try await shot()
        #expect(Self.field("position", in: stuck) == nil)
        #expect(stuck.range(of: Data("aroha:position".utf8)) == nil)
    }

    /// What the screen would show, as a grey that says the second.
    private static func screen(_ position: Double) throws -> FrameCapture.Shown {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        let buffer = try #require(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddress(buffer), Int32(40 + 6 * Int(position)), CVPixelBufferGetDataSize(buffer))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return FrameCapture.Shown(video: buffer, subtitles: [], place: CGRect(x: 0, y: 0, width: 320, height: 180))
    }

    /// Asked for by voice: the picture is the one from before, and so is the position it names.
    @Test func aLateScreenshotGoesBack() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shots-\(UUID().uuidString)")
        let before = Settings.defaults.object(forKey: SettingKey.screenshotFolder.rawValue)
        Settings.set(.screenshotFolder, folder.path)
        defer {
            Settings.set(.screenshotFolder, before)
            try? FileManager.default.removeItem(at: folder)
        }
        let model = try await GeneratedSubtitlesTests.playing(try Self.brightening())
        defer { model.stop() }
        model.session.history = FrameHistory(model) { [weak model] _ in model.flatMap { try? Self.screen($0.livePosition) } }
        defer { model.keepsRecentPictures = false }
        model.seek(to: 4)
        model._setPaused(false)
        try #require(await TestRoom.until(10) { model.livePosition > 8 })
        let now = model.livePosition
        let past = try Data(contentsOf: try #require(await model.screenshot(includeSubtitles: false, ago: 2)))
        let position = try #require(Self.field("position", in: past).flatMap(Double.init))
        // The film has one picture a second, and the position is that of the picture.
        #expect((1.4...3.2).contains(now - position), "\(position), asked at \(now)")
        let latest = try Data(contentsOf: try #require(await model.screenshot(includeSubtitles: false, ago: 0.01)))
        #expect(try Self.brightness(latest) > Self.brightness(past) + 5)

        // Right after a jump there is nothing from before it.
        model.seek(to: 20)
        try #require(await TestRoom.until(5) { model.isPictureSettled && model.livePosition >= 20 })
        try await Task.sleep(for: .milliseconds(400))
        let jumped = try Data(contentsOf: try #require(await model.screenshot(includeSubtitles: false, ago: 2)))
        #expect(Self.field("position", in: jumped).flatMap(Double.init).map { $0 >= 19.9 } == true)
    }

    @Test func twoScreenshotsOfOneSeekAreTwoFiles() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shots-\(UUID().uuidString)")
        let before = Settings.defaults.object(forKey: SettingKey.screenshotFolder.rawValue)
        Settings.set(.screenshotFolder, folder.path)
        defer {
            Settings.set(.screenshotFolder, before)
            try? FileManager.default.removeItem(at: folder)
        }
        let model = try await GeneratedSubtitlesTests.playing(try Self.brightening())
        defer { model.stop() }
        model.seek(to: 12)
        async let one = model.screenshot(includeSubtitles: true)
        async let other = model.screenshot(includeSubtitles: false)
        let files = [try #require(await one), try #require(await other)]
        #expect(files[0] != files[1])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
        for file in files {
            let data = try Data(contentsOf: file)
            #expect(Self.field("position", in: data) == "12.0")
            // mpv wrote these, and adds no name of its own.
            for word in ["grey", "aroha-screenshot-test"] { #expect(data.range(of: Data(word.utf8)) == nil, "\(word)") }
        }
    }

    /// Season 2 is another Bangumi subject than the one the server gives for the show.
    @Test func laterSeasonDoesNotClaimTheFirstOnesSubject() {
        var request = Self.episode()
        request.source?.item.parentIndex = 2
        let metadata = ScreenshotMetadata(request, position: 1, works: WorkStore(fileURL: nil))
        #expect(metadata.ids["bangumi"] == nil)
        #expect(metadata.ids["tmdb"] == "209867")
    }

    /// A broken or foreign file is left as it is.
    @Test func whatIsNoPictureStaysUntouched() throws {
        let metadata = ScreenshotMetadata(Self.episode(), position: 1, works: WorkStore(fileURL: nil))
        let whole = try #require({
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("shot-\(UUID().uuidString).png")
            defer { try? FileManager.default.removeItem(at: file) }
            return FrameCapture.write(try Self.picture(), to: file) ? try Data(contentsOf: file) : nil
        }())
        for data in [Data(), Data("no picture".utf8), whole.dropLast(20)] {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("shot-\(UUID().uuidString).png")
            defer { try? FileManager.default.removeItem(at: file) }
            try data.write(to: file)
            #expect(!metadata.embed(in: file))
            #expect(try Data(contentsOf: file) == data)
        }
    }
}
