import Foundation
import Testing
@testable import ArohaCore

private func json(_ s: String) -> JSONValue { try! JSONValue.parse(Data(s.utf8)) }

/// `/library/metadata/{id}?includeMarkers=1&includeChapters=1` for an episode (PMS 1.40 shape).
private let plexEpisode = """
{"MediaContainer":{"size":1,"Metadata":[{
 "ratingKey":"5001","key":"/library/metadata/5001","parentRatingKey":"5000","grandparentRatingKey":"4000",
 "type":"episode","title":"Pilot","grandparentTitle":"Show","parentTitle":"Season 1","contentRating":"TV-14",
 "summary":"First.","index":1,"parentIndex":1,"year":2020,"originallyAvailableAt":"2020-01-05","duration":1420000,
 "viewOffset":61000,"viewCount":0,"lastViewedAt":1700000000,"addedAt":1600000000,
 "thumb":"/library/metadata/5001/thumb/1","art":"/library/metadata/4000/art/2","grandparentThumb":"/library/metadata/4000/thumb/3",
 "grandparentArt":"/library/metadata/4000/art/2",
 "Guid":[{"id":"imdb://tt0001"},{"id":"tmdb://123"},{"id":"tvdb://456"}],
 "Role":[{"id":11,"tag":"Actor A","role":"Hero","thumb":"https://metadata-static.plex.tv/a.jpg"}],
 "Director":[{"id":12,"tag":"Dir"}],
 "Media":[{"id":1,"duration":1420000,"width":3840,"height":2160,"videoCodec":"hevc","audioCodec":"eac3","container":"mkv",
   "Part":[{"id":77,"key":"/library/parts/77/1600000000/file.mkv","duration":1420000,"file":"/media/show/s01e01.mkv",
     "Stream":[{"id":101,"streamType":1,"codec":"hevc","colorTrc":"smpte2084","displayTitle":"4K HDR10"},
               {"id":102,"streamType":2,"codec":"eac3","channels":6,"languageCode":"eng","default":true,"displayTitle":"English (EAC3 5.1)"},
               {"id":103,"streamType":3,"codec":"srt","languageCode":"chi","key":"/library/streams/103","displayTitle":"中文 (SRT 外挂)"},
               {"id":104,"streamType":3,"codec":"pgs","languageCode":"eng","forced":"1"}]}]}],
 "Marker":[{"type":"intro","startTimeOffset":30000,"endTimeOffset":120000},{"type":"credits","startTimeOffset":1300000,"endTimeOffset":1420000},
           {"type":"commercial","startTimeOffset":1,"endTimeOffset":2}],
 "Chapter":[{"tag":"Start","startTimeOffset":0},{"tag":"Middle","startTimeOffset":700000}]
}]}}
"""

@Test func plexEpisodeMapping() {
    let j = json(plexEpisode)["MediaContainer"]["Metadata"][0]
    let m = PlexMapper.item(j, serverId: "px")
    #expect(m.ref.itemId == "5001" && m.kind == .episode && m.title == "Pilot")
    #expect(m.seriesId == "4000" && m.seasonId == "5000" && m.seriesTitle == "Show" && m.episodeLabel == "S1:E1")
    #expect(m.runtime == 1420 && m.user.position == 61 && !m.user.played)
    #expect(m.providerIds == ["imdb": "tt0001", "tmdb": "123", "tvdb": "456"])
    #expect(m.people.map(\.name) == ["Actor A", "Dir"] && m.people[0].role == "Hero")
    #expect(m.isHDR && m.width == 3840 && m.container == "mkv")
    #expect(m.images[.primary] == "/library/metadata/5001/thumb/1")
    #expect(m.imageFallbackItemId == "4000" && m.imageFallbackTags[.primary] == "/library/metadata/4000/thumb/3")
    #expect(m.dateAdded == Date(timeIntervalSince1970: 1600000000))

    #expect(PlexMapper.markers(j) == [Marker(kind: .intro, start: 30, end: 120), Marker(kind: .credits, start: 1300, end: 1420)])
    #expect(PlexMapper.chapters(j).map(\.start) == [0, 700])
    let streams = PlexMapper.streams(j["Media"][0]["Part"][0]["Stream"].array) { URL(string: "https://p\($0)") }
    #expect(streams.map(\.index) == [101, 102, 103, 104])
    #expect(streams[1].isDefault && streams[1].channels == 6)
    #expect(streams[2].isExternal && streams[2].deliveryURL?.absoluteString == "https://p/library/streams/103")
    #expect(!streams[3].isExternal && streams[3].isForced)
}

@Test func plexShowAndLibrary() {
    let show = PlexMapper.item(json("""
    {"ratingKey":"4000","type":"show","title":"Show","leafCount":10,"viewedLeafCount":10,"childCount":2,"userRating":10,
     "Genre":[{"tag":"Drama"}],"studio":"HBO","Image":[{"type":"clearLogo","url":"/library/metadata/4000/clearLogo/9"}]}
    """), serverId: "px")
    #expect(show.kind == .series && show.user.played && show.user.unplayedCount == 0 && show.user.favorite)
    #expect(show.childCount == 10 && show.genres == ["Drama"] && show.studios == ["HBO"])
    #expect(show.images[.logo] == "/library/metadata/4000/clearLogo/9")

    let lib = PlexMapper.library(json(#"{"key":"3","title":"Anime","type":"show"}"#), serverId: "px")
    #expect(lib.itemId == "section-3" && lib.collectionType == "tvshows")

    let track = PlexMapper.item(json("""
    {"ratingKey":"9","type":"track","title":"Song","parentTitle":"Album","grandparentTitle":"Artist","parentRatingKey":"8",
     "index":2,"parentIndex":1,"duration":200000,"parentThumb":"/a/thumb"}
    """), serverId: "px")
    #expect(track.kind == .track && track.album == "Album" && track.albumArtist == "Artist" && track.albumId == "8")
    #expect(track.imageFallbackTags[.primary] == "/a/thumb")
}

@Test func plexSearchHubs() {
    let j = json("""
    {"MediaContainer":{"Hub":[
      {"type":"movie","Metadata":[{"ratingKey":"1","type":"movie","title":"M"}]},
      {"type":"actor","Directory":[{"id":55,"tag":"Some Actor","thumb":"https://x/a.jpg"}]},
      {"type":"show","Metadata":[{"ratingKey":"2","type":"show","title":"S"}]}]}}
    """)
    let r = PlexMapper.searchResults(j, serverId: "px")
    #expect(r.map(\.kind) == [.movie, .person, .series])
    #expect(r[1].title == "Some Actor" && r[1].ref.itemId == "55")
}

@Test func plexListRowGuidsBecomeProviderIds() {
    let r = PlexMapper.searchResults(json("""
    {"MediaContainer":{"Hub":[{"type":"show","Metadata":[
      {"ratingKey":"2","type":"show","title":"S","Guid":[{"id":"tmdb://123"},{"id":"tvdb://456"}]}]}]}}
    """), serverId: "px")
    #expect(r.first?.providerIds == ["tmdb": "123", "tvdb": "456"])
}

@Test func plexContainerKeyQueryIsKept() throws {
    let acct = ServerAccount(id: "m", kind: .plex, name: "P", url: "https://plex.example:32400", userId: "1", userName: nil, tokenRef: nil)
    let c = PlexClient(account: acct, token: "TOK")
    let u = try c.url("/library/sections/1/all?type=2", PlexClient.page(start: 0, size: 24) + [PlexClient.includeGuids])
    #expect(u.query == "type=2&X-Plex-Container-Start=0&X-Plex-Container-Size=24&includeGuids=1")
}

@Test func plexConnectionOrder() {
    let conns = json("""
    [{"uri":"https://relay.plex.direct:8443","local":false,"relay":true,"protocol":"https"},
     {"uri":"https://1-2-3-4.x.plex.direct:32400","local":false,"relay":false,"protocol":"https"},
     {"uri":"http://192.168.1.2:32400","local":true,"relay":false,"protocol":"http"},
     {"uri":"https://192-168-1-2.x.plex.direct:32400","local":true,"relay":false,"protocol":"https"}]
    """).array
    #expect(PlexSignIn.orderedConnections(conns) == [
        "https://192-168-1-2.x.plex.direct:32400", "http://192.168.1.2:32400",
        "https://1-2-3-4.x.plex.direct:32400", "https://relay.plex.direct:8443",
    ])
}

@Test func plexURLs() async {
    let acct = ServerAccount(id: "m", kind: .plex, name: "P", url: "https://plex.example:32400", userId: "1", userName: nil, tokenRef: nil)
    let c = PlexClient(account: acct, token: "TOK")
    let img = c.imageURL(itemId: "1", kind: .primary, tag: "/library/metadata/1/thumb/2", index: 0, maxWidth: 300)!.absoluteString
    #expect(img.hasPrefix("https://plex.example:32400/photo/:/transcode?"))
    #expect(img.contains("width=300") && img.contains("url=/library/metadata/1/thumb/2") && img.contains("X-Plex-Token=TOK"))
    let raw = c.imageURL(itemId: "1", kind: .primary, tag: "/library/metadata/1/thumb/2", index: 0, maxWidth: nil)!.absoluteString
    #expect(raw == "https://plex.example:32400/library/metadata/1/thumb/2?X-Plex-Token=TOK")
    let pin = PlexSignIn.authURL(code: "ABCD").absoluteString
    #expect(pin.hasPrefix("https://app.plex.tv/auth#?clientID=") && pin.contains("code=ABCD") && pin.contains("Aroha"))
    #expect(PlexClient.sortParam(.dateAdded, ascending: false) == "addedAt:desc")
}

@Test func plexPasswordSignInIsUnsupported() async {
    await #expect(throws: MediaServerError.self) {
        _ = try await PlexAuthenticator().signIn(url: "x", user: "u", password: "p")
    }
}
