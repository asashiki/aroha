import Foundation
import Testing
@testable import ArohaCore

private func json(_ s: String) -> JSONValue { try! JSONValue.parse(Data(s.utf8)) }

/// Shape taken from a real Emby 4.x `/Shows/{id}/Episodes?Fields=MediaStreams,Chapters,ProviderIds` item.
private let embyEpisode = """
{"Name":"重生","Id":"921525","Type":"Episode","Container":"mkv","PremiereDate":"2021-04-11T00:00:00.0000000Z",
 "DateCreated":"2026-12-03T18:56:00.5000000Z","RunTimeTicks":14214200000,"IndexNumber":1,"ParentIndexNumber":1,
 "ProviderIds":{"Tvdb":"8091388","Imdb":"tt13655274"},"SeriesName":"重生之道","SeriesId":"696192","SeasonId":"696261",
 "SeasonName":"第 1 季","SeriesPrimaryImageTag":"sp","ParentBackdropItemId":"696192","ParentBackdropImageTags":["sb"],
 "ParentLogoItemId":"696192","ParentLogoImageTag":"sl","ImageTags":{"Primary":"ep"},"BackdropImageTags":[],
 "UserData":{"PlaybackPositionTicks":780000000,"PlayCount":1,"IsFavorite":true,"Played":false,"LastPlayedDate":"2026-12-01T10:00:00.0000000Z"},
 "People":[{"Name":"新祐树","Id":"234126","Role":"Takemichi (voice)","Type":"Actor","PrimaryImageTag":"p1"},{"Name":"NoId"}],
 "Studios":[{"Name":"MBS","Id":1370}],
 "MediaSources":[{"Id":"mediasource_921525","Container":"mkv","MediaStreams":[
   {"Codec":"hevc","Type":"Video","Index":0,"Width":3840,"Height":2160,"VideoRange":"HDR 10","IsDefault":true},
   {"Codec":"flac","Type":"Audio","Index":1,"Channels":2,"Language":"jpn","IsDefault":true,"DisplayTitle":"Japanese FLAC stereo"},
   {"Codec":"subrip","Type":"Subtitle","Index":2,"Language":"chi","Title":"CHS","IsExternal":false,"DeliveryMethod":"External"},
   {"Codec":"ass","Type":"Subtitle","Index":3,"Language":"chi","IsExternal":true,"DeliveryUrl":"/Videos/921525/ms/Subtitles/3/0/Stream.ass"},
   {"Type":"Attachment","Index":4}
 ]}],
 "Chapters":[{"StartPositionTicks":0,"Name":"Chapter 01","MarkerType":"Chapter"},
   {"StartPositionTicks":50000000,"Name":"Intro","MarkerType":"IntroStart"},
   {"StartPositionTicks":950000000,"Name":"Intro End","MarkerType":"IntroEnd"},
   {"StartPositionTicks":13299540000,"Name":"Credits","MarkerType":"CreditsStart"}]}
"""

@Test func embyEpisodeMapping() {
    let m = EmbyMapper.item(json(embyEpisode), serverId: "s")
    #expect(m.ref == ItemRef(serverId: "s", itemId: "921525"))
    #expect(m.kind == .episode)
    #expect(m.title == "重生")
    #expect(m.episodeLabel == "S1:E1")
    #expect(abs((m.runtime ?? 0) - 1421.42) < 0.001)
    #expect(m.user.position == 78)
    #expect(m.user.favorite && !m.user.played && m.user.playCount == 1)
    #expect(m.user.lastPlayed != nil)
    #expect(m.providerIds == ["tvdb": "8091388", "imdb": "tt13655274"])
    #expect(m.people.count == 1 && m.people[0].imageTag == "p1")
    #expect(m.studios == ["MBS"])
    #expect(m.seriesId == "696192" && m.seriesTitle == "重生之道" && m.seasonTitle == "第 1 季")
    #expect(m.images[.primary] == "ep")
    #expect(m.imageFallbackItemId == "696192")
    #expect(m.imageFallbackTags == [.primary: "sp", .backdrop: "sb", .logo: "sl"])
    #expect(m.width == 3840 && m.isHDR && m.videoCodec == "hevc" && m.audioCodec == "flac")
    #expect(m.year == nil)
    let cal = Calendar(identifier: .gregorian)
    var utc = cal; utc.timeZone = TimeZone(identifier: "UTC")!
    #expect(utc.component(.year, from: m.premiereDate!) == 2021)
    #expect(abs(m.dateAdded!.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) - 0.5) < 0.001)
}

@Test func embyEpisodeBackdropFallsBackToSeries() {
    struct Fake: MediaServerClient {
        var account = ServerAccount(id: "s", kind: .emby, name: "", url: "https://e", userId: "u", userName: nil, tokenRef: nil)
        func libraries() async throws -> [Library] { [] }
        func homeSections() async throws -> [HomeSection] { [] }
        func items(_ query: ItemQuery) async throws -> ItemPage { .init(items: [], total: 0) }
        func item(_ id: String) async throws -> MediaItem { fatalError() }
        func children(of id: String) async throws -> [MediaItem] { [] }
        func seasons(seriesId: String) async throws -> [MediaItem] { [] }
        func episodes(seriesId: String, seasonId: String?) async throws -> [MediaItem] { [] }
        func nextUp(seriesId: String?) async throws -> [MediaItem] { [] }
        func similar(to id: String) async throws -> [MediaItem] { [] }
        func search(_ term: String, limit: Int) async throws -> [MediaItem] { [] }
        func genres(parentId: String?) async throws -> [String] { [] }
        func imageURL(itemId: String, kind: ImageKind, tag: String?, index: Int, maxWidth: Int?) -> URL? {
            URL(string: "https://e/\(itemId)/\(kind.rawValue)/\(tag ?? "")")
        }
        func personImageURL(_ person: Person, maxWidth: Int?) -> URL? { nil }
        func playbackSource(for item: MediaItem, startPosition: Double?, audioStream: Int?, subtitleStream: Int?) async throws -> PlaybackSource { fatalError() }
        func report(_ report: PlaybackReport, source: PlaybackSource, position: Double, paused: Bool) async {}
        func setPlayed(_ itemId: String, _ played: Bool) async throws {}
        func setFavorite(_ itemId: String, _ favorite: Bool) async throws {}
    }
    let m = EmbyMapper.item(json(embyEpisode), serverId: "s")
    #expect(Fake().imageURL(for: m, kind: .backdrop)?.absoluteString == "https://e/696192/backdrop/sb")
    #expect(Fake().imageURL(for: m, kind: .primary)?.absoluteString == "https://e/921525/primary/ep")
}

@Test func embyStreamsChaptersMarkers() {
    let j = json(embyEpisode)
    let streams = EmbyMapper.streams(j["MediaSources"][0]["MediaStreams"].array) { idx, codec, delivery in
        URL(string: "https://e\(delivery ?? "/gen/\(idx).\(codec ?? "")")")
    }
    #expect(streams.map(\.kind) == [.video, .audio, .subtitle, .subtitle])
    #expect(streams[1].channels == 2 && streams[1].language == "jpn")
    #expect(streams[2].deliveryURL == nil) // embedded: mpv reads it from the container
    #expect(streams[3].isExternal && streams[3].deliveryURL?.absoluteString == "https://e/Videos/921525/ms/Subtitles/3/0/Stream.ass")

    let chapters = EmbyMapper.chapters(j["Chapters"].array)
    #expect(chapters.count == 1) // marker entries are not chapters
    let markers = EmbyMapper.markers(chapters: j["Chapters"].array, runtime: 1421.42)
    // CreditsStart alone cannot distinguish an ending song from the scene after it.
    #expect(markers == [Marker(kind: .intro, start: 5, end: 95)])
}

@Test func chapterNameMarkers() {
    let chs = json("""
    [{"StartPositionTicks":0,"Name":"Prologue"},{"StartPositionTicks":600000000,"Name":"Opening"},
     {"StartPositionTicks":1500000000,"Name":"Part A"},{"StartPositionTicks":13000000000,"Name":"ED"}]
    """).array
    let m = EmbyMapper.markers(chapters: chs, runtime: 1420)
    #expect(m == [Marker(kind: .intro, start: 60, end: 150)])
}

@Test func partialMarkersPreservePostCreditsScene() {
    let chs = json("""
    [{"StartPositionTicks":100000000,"MarkerType":"IntroStart"},
     {"StartPositionTicks":1000000000,"MarkerType":"IntroEnd"},
     {"StartPositionTicks":13000000000,"Name":"ED"},
     {"StartPositionTicks":13900000000,"Name":"After credits"}]
    """).array
    #expect(EmbyMapper.markers(chapters: chs, runtime: 1420) ==
            [Marker(kind: .intro, start: 10, end: 100), Marker(kind: .credits, start: 1300, end: 1390)])
}

@Test func jellyfinMovieAndSegments() {
    let j = json("""
    {"Name":"Big Buck","Id":"abc","Type":"Movie","ProductionYear":2008,"RunTimeTicks":5964800000,"CommunityRating":6.5,
     "ProviderIds":{"Tmdb":"10378","IMDB":"tt1254207"},"ImageTags":{"Primary":"p","Logo":"l"},"BackdropImageTags":["b0","b1"],
     "UserData":{"PlaybackPositionTicks":0,"PlayCount":2,"IsFavorite":false,"Played":true},
     "MediaStreams":[{"Codec":"hevc","Type":"Video","Index":0,"Width":1920,"Height":1080,"VideoRange":"HDR","VideoRangeType":"DOVIWithHDR10"}]}
    """)
    let m = EmbyMapper.item(j, serverId: "jf")
    #expect(m.kind == .movie && m.year == 2008 && m.user.played && m.user.playCount == 2)
    #expect(m.providerIds == ["tmdb": "10378", "imdb": "tt1254207"])
    #expect(m.backdrops == ["b0", "b1"] && m.images[.backdrop] == "b0" && m.images[.logo] == "l")
    #expect(m.isHDR)
    #expect(m.progress == nil)

    let seg = json("""
    {"Items":[{"Type":"Intro","StartTicks":10000000,"EndTicks":900000000},{"Type":"Outro","StartTicks":5500000000,"EndTicks":5964800000},
              {"Type":"Commercial","StartTicks":1,"EndTicks":2},{"Type":"Recap","StartTicks":0,"EndTicks":0}]}
    """)
    #expect(EmbyMapper.segmentMarkers(seg) == [Marker(kind: .intro, start: 1, end: 90), Marker(kind: .credits, start: 550, end: 596.48)])
}

@Test func embyKindsAndMusic() {
    #expect(EmbyMapper.kind("MusicAlbum") == .musicAlbum)
    #expect(EmbyMapper.kind("MusicArtist") == .musicArtist)
    #expect(EmbyMapper.kind("Audio") == .track)
    #expect(EmbyMapper.kind("TvChannel") == .liveChannel)
    #expect(EmbyMapper.kind("BoxSet") == .collection)
    let t = EmbyMapper.item(json("""
    {"Name":"Song","Id":"t1","Type":"Audio","IndexNumber":3,"ParentIndexNumber":1,"Album":"Alb","AlbumId":"a1",
     "AlbumPrimaryImageTag":"ap","AlbumArtist":"AA","ArtistItems":[{"Name":"X"},{"Name":"Y"}],"RunTimeTicks":2000000000}
    """), serverId: "s")
    #expect(t.kind == .track && t.index == 3 && t.album == "Alb" && t.albumArtist == "AA" && t.artists == ["X", "Y"])
    #expect(t.imageFallbackItemId == "a1" && t.imageFallbackTags[.primary] == "ap" && t.runtime == 200)
    let sdr = EmbyMapper.item(json(#"{"Id":"x","Type":"Movie","MediaStreams":[{"Type":"Video","Index":0,"VideoRange":"SDR","ExtendedVideoType":"None"}]}"#), serverId: "s")
    #expect(!sdr.isHDR)
    let bt709 = EmbyMapper.item(json(#"{"Id":"x2","Type":"Movie","MediaStreams":[{"Type":"Video","Index":0,"VideoRange":"BT709","VideoRangeType":"BT709"}]}"#), serverId: "s")
    #expect(!bt709.isHDR)
    let na = EmbyMapper.item(json(#"{"Id":"x3","Type":"Movie","MediaStreams":[{"Type":"Video","Index":0,"VideoRange":"NA","ExtendedVideoType":"N/A"}]}"#), serverId: "s")
    #expect(!na.isHDR)
}

@Test func embyAbsoluteSubpathDedup() {
    let acct = ServerAccount(id: "s", kind: .emby, name: "Proxy", url: "https://host.example:8096/emby/", userId: "u", userName: nil, tokenRef: nil)
    let c = EmbyClient(account: acct, token: "T")
    #expect(c.absolute("/emby/Videos/42/stream?static=true") == "https://host.example:8096/emby/Videos/42/stream?static=true")
    #expect(c.absolute("/Videos/42/stream?static=true") == "https://host.example:8096/emby/Videos/42/stream?static=true")
    #expect(c.absolute("Videos/42/stream") == "https://host.example:8096/emby/Videos/42/stream")
    #expect(c.absolute("/emby2/Videos/42/stream") == "https://host.example:8096/emby/emby2/Videos/42/stream")
    #expect(c.absolute("https://cdn.example/video.mkv") == "https://cdn.example/video.mkv")

    let deepAcct = ServerAccount(id: "s2", kind: .emby, name: "Deep", url: "https://host.example/media/emby", userId: "u", userName: nil, tokenRef: nil)
    let deep = EmbyClient(account: deepAcct, token: "T")
    #expect(deep.absolute("/media/emby/Videos/1/stream") == "https://host.example/media/emby/Videos/1/stream")
    #expect(deep.absolute("/Videos/1/stream") == "https://host.example/media/emby/Videos/1/stream")
}

@Test func embyClientImageURLAndQuery() async {
    let acct = ServerAccount(id: "s", kind: .emby, name: "n", url: "https://e.example/", userId: "u", userName: nil, tokenRef: nil)
    let c = EmbyClient(account: acct, token: "SECRET")
    let u = c.imageURL(itemId: "42", kind: .backdrop, tag: "t", index: 0, maxWidth: 800)!.absoluteString
    #expect(u.hasPrefix("https://e.example/Items/42/Images/Backdrop/0?"))
    #expect(u.contains("tag=t") && u.contains("maxWidth=800") && u.contains("quality=90") && u.contains("api_key=SECRET"))
    #expect(!Log.redact(u).contains("SECRET"))
    var q = ItemQuery(parentId: "p", kinds: [.movie, .series], sort: .dateAdded, ascending: false, start: 20, limit: 10)
    q.genres = ["A", "B"]; q.years = [2020]; q.unplayedOnly = true; q.favoritesOnly = true; q.searchTerm = "x"
    let items = Dictionary(c.queryItems(q).compactMap { k, v in v.map { (k, $0) } }, uniquingKeysWith: { a, _ in a })
    #expect(items["IncludeItemTypes"] == "Movie,Series")
    #expect(items["SortOrder"] == "Descending" && items["SortBy"]?.hasPrefix("DateCreated") == true)
    #expect(items["Genres"] == "A|B" && items["Years"] == "2020" && items["Filters"] == "IsUnplayed,IsFavorite")
    #expect(items["StartIndex"] == "20" && items["Limit"] == "10" && items["SearchTerm"] == "x" && items["ParentId"] == "p")
}

@Test func authHeaders() {
    var r = URLRequest(url: URL(string: "https://x")!)
    EmbyClient.applyAuth(&r, kind: .jellyfin, token: "T")
    #expect(r.value(forHTTPHeaderField: "Authorization")?.hasPrefix("MediaBrowser Client=\"Aroha\"") == true)
    #expect(r.value(forHTTPHeaderField: "Authorization")?.contains("Token=\"T\"") == true)
    #expect(r.value(forHTTPHeaderField: "X-Emby-Token") == nil)
    var e = URLRequest(url: URL(string: "https://x")!)
    EmbyClient.applyAuth(&e, kind: .emby, token: "T")
    #expect(e.value(forHTTPHeaderField: "X-Emby-Token") == "T")
    #expect(e.value(forHTTPHeaderField: "X-Emby-Authorization")?.contains("Version=\"2.0\"") == true)
}

@Test func itemSavedWithoutSeriesProviderIdsDecodes() throws {
    var item = EmbyMapper.item(json(embyEpisode), serverId: "s")
    item.seriesProviderIds = ["tvdb": "1"]
    let data = try JSONEncoder().encode(item)
    var saved = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    saved["seriesProviderIds"] = nil
    let old = try JSONDecoder().decode(MediaItem.self, from: JSONSerialization.data(withJSONObject: saved))
    item.seriesProviderIds = nil
    #expect(old == item)
}

@Test func dates() {
    let d = ServerDates.parse("2021-04-11T12:30:00.1234567Z")!
    #expect(abs(d.timeIntervalSince1970 - 1618144200.1234567) < 0.0001)
    #expect(ServerDates.parse("2021-04-11T12:30:00+02:00")!.timeIntervalSince1970 == 1618144200 - 7200)
    #expect(ServerDates.parse("2021-04-11") != nil)
    #expect(ServerDates.parse("") == nil)
}
