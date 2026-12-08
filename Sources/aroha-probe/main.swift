import ArohaCore
import Foundation

// Headless checks against the signed-in servers (`~/Library/Application Support/Aroha/servers.json`).
// Never prints tokens: every URL goes through `Log.redact`.
//
//   aroha-probe servers | libraries | home | search <term> | item <serverId/itemId> | playback <serverId/itemId>
//               items <serverId/libraryId> | seasons <serverId/seriesId> | episodes <serverId/seriesId>
//               similar <serverId/itemId> | genres [serverId/libraryId] | nextup | live | detect <url> | cache

func out(_ s: String) { print(Log.redact(s)) }

func fmtTime(_ s: Double?) -> String {
    guard let s else { return "-" }
    return String(format: "%d:%02d:%02d", Int(s) / 3600, Int(s) / 60 % 60, Int(s) % 60)
}

func line(_ m: MediaItem) -> String {
    var parts = ["[\(m.kind.rawValue)]", m.title]
    if let y = m.year { parts.append("(\(y))") }
    if let e = m.episodeLabel { parts.append(e) }
    if let s = m.seriesTitle { parts.append("· \(s)") }
    if m.user.played { parts.append("✓") }
    if m.user.position > 0 { parts.append("@\(fmtTime(m.user.position))") }
    if let u = m.user.unplayedCount, u > 0 { parts.append("未看\(u)") }
    parts.append("id=\(m.ref.itemId)")
    return parts.joined(separator: " ")
}

@MainActor
func clients() -> [any MediaServerClient] {
    ServerKinds.registerAll()
    ServerManager.shared.load()
    return ServerManager.shared.allClients
}

@MainActor
func resolve(_ arg: String?) throws -> (any MediaServerClient, String) {
    guard let arg else { throw MediaServerError.badURL("需要 <serverId/itemId>") }
    let cs = clients()
    let parts = arg.split(separator: "/", maxSplits: 1).map(String.init)
    if parts.count == 2, let c = cs.first(where: { $0.account.id == parts[0] }) { return (c, parts[1]) }
    guard let c = cs.first else { throw MediaServerError.notSignedIn }
    return (c, parts.last ?? arg)
}

@MainActor
func run(_ args: [String]) async throws {
    let cmd = args.first ?? "servers"
    let rest = Array(args.dropFirst())
    switch cmd {
    case "servers":
        let cs = clients()
        out("accounts: \(ServerManager.shared.accounts.count), clients: \(cs.count)")
        for a in ServerManager.shared.accounts {
            out("- \(a.kind.displayName) \(a.name) id=\(a.id) url=\(a.url) user=\(a.userName ?? "?") token=\(ServerManager.shared.client(a.id) != nil ? "ok" : "MISSING")")
        }
    case "detect":
        guard let u = rest.first else { throw MediaServerError.badURL("需要 url") }
        out("kind: \(await ServerDetection.detectKind(url: u)?.rawValue ?? "nil")")
    case "libraries":
        for c in clients() {
            let libs = try await c.libraries()
            out("\(c.account.name): \(libs.count) libraries")
            for l in libs { out("  \(l.name) [\(l.collectionType ?? "-")] id=\(l.itemId)") }
        }
    case "home":
        for c in clients() {
            let t0 = Date()
            let secs = try await c.homeSections()
            out("\(c.account.name): \(secs.count) sections in \(String(format: "%.1f", Date().timeIntervalSince(t0)))s")
            for s in secs {
                out("  [\(s.kind.rawValue)] \(s.title): \(s.items.count)")
                for m in s.items.prefix(2) {
                    let img = c.imageURL(for: m, kind: .primary, maxWidth: 300)?.absoluteString ?? "no image"
                    out("     \(line(m)) img=\(img)")
                }
            }
        }
    case "search":
        let term = rest.joined(separator: " ")
        for c in clients() {
            let r = try await c.search(term, limit: 30)
            let byKind = Dictionary(grouping: r, by: \.kind).map { "\($0.key.rawValue)=\($0.value.count)" }.sorted()
            out("\(c.account.name): \(r.count) results \(byKind)")
            for m in r.prefix(12) { out("  \(line(m))") }
        }
    case "item":
        let (c, id) = try resolve(rest.first)
        let m = try await c.item(id)
        out(line(m))
        out("  original=\(m.originalTitle ?? "-") sort=\(m.sortTitle ?? "-") runtime=\(fmtTime(m.runtime)) rating=\(m.communityRating.map { String($0) } ?? "-") official=\(m.officialRating ?? "-")")
        out("  genres=\(m.genres) studios=\(m.studios) tags=\(m.tags.prefix(5))")
        out("  providerIds=\(m.providerIds)")
        out("  people=\(m.people.count): \(m.people.prefix(4).map { "\($0.name)(\($0.type ?? "-"):\($0.role ?? "-"))" })")
        out("  series=\(m.seriesTitle ?? "-")/\(m.seriesId ?? "-") season=\(m.seasonTitle ?? "-") index=\(m.index.map(String.init) ?? "-") parentIndex=\(m.parentIndex.map(String.init) ?? "-") children=\(m.childCount.map(String.init) ?? "-")")
        out("  video=\(m.width ?? 0)x\(m.height ?? 0) \(m.videoCodec ?? "-") hdr=\(m.isHDR) audio=\(m.audioCodec ?? "-") container=\(m.container ?? "-")")
        out("  user: played=\(m.user.played) fav=\(m.user.favorite) pos=\(fmtTime(m.user.position)) plays=\(m.user.playCount) unplayed=\(m.user.unplayedCount.map(String.init) ?? "-")")
        out("  images=\(m.images.keys.map(\.rawValue).sorted()) backdrops=\(m.backdrops.count) fallback=\(m.imageFallbackItemId ?? "-"):\(m.imageFallbackTags.keys.map(\.rawValue).sorted())")
        out("  primary=\(c.imageURL(for: m, kind: .primary, maxWidth: 400)?.absoluteString ?? "-")")
        out("  backdrop=\(c.imageURL(for: m, kind: .backdrop, maxWidth: 1280)?.absoluteString ?? "-")")
        if let p = m.people.first { out("  person img=\(c.personImageURL(p, maxWidth: 200)?.absoluteString ?? "-")") }
        if let o = m.overview { out("  overview=\(o.prefix(80))…") }
    case "playback":
        let (c, id) = try resolve(rest.first)
        let m = try await c.item(id)
        let t0 = Date()
        let p = try await c.playbackSource(for: m, startPosition: nil, audioStream: nil, subtitleStream: nil)
        out("\(line(p.item)) in \(String(format: "%.1f", Date().timeIntervalSince(t0)))s")
        out("  url=\(p.url.absoluteString)")
        out("  direct=\(p.isDirectPlay) mediaSource=\(p.mediaSourceId ?? "-") session=\(p.playSessionId != nil) start=\(fmtTime(p.startPosition)) duration=\(fmtTime(p.duration))")
        out("  headers=\(p.headers.keys.sorted())")
        out("  streams=\(p.streams.count)")
        for s in p.streams {
            out("    #\(s.index) \(s.kind.rawValue) \(s.codec ?? "-") lang=\(s.language ?? "-") \"\(s.displayTitle)\" default=\(s.isDefault) external=\(s.isExternal) \(s.deliveryURL?.absoluteString ?? "")")
        }
        out("  chapters=\(p.chapters.count): \(p.chapters.prefix(6).map { "\(fmtTime($0.start)) \($0.title ?? "")" })")
        out("  markers=\(p.markers.map { "\($0.kind.rawValue) \(fmtTime($0.start))–\(fmtTime($0.end))" })")
        // Reachability of the stream (first bytes only).
        var r = URLRequest(url: p.url)
        for (k, v) in p.headers { r.setValue(v, forHTTPHeaderField: k) }
        r.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
        r.timeoutInterval = 20
        if let (d, resp) = try? await URLSession.shared.data(for: r), let h = resp as? HTTPURLResponse {
            out("  stream check: HTTP \(h.statusCode), \(d.count) bytes, type=\(h.value(forHTTPHeaderField: "Content-Type") ?? "-")")
        } else {
            out("  stream check: failed")
        }
        if rest.contains("--report") {
            await c.report(.started, source: p, position: p.startPosition, paused: false)
            await c.report(.progress, source: p, position: p.startPosition, paused: false)
            await c.report(.stopped, source: p, position: p.startPosition, paused: false)
            let after = try await c.item(id)
            out("  reported start/progress/stop; position now \(fmtTime(after.user.position))")
        }
    case "items":
        let (c, id) = try resolve(rest.first)
        var q = ItemQuery(parentId: id, sort: .dateAdded, ascending: false, limit: 10)
        if rest.contains("--unplayed") { q.unplayedOnly = true }
        if let g = rest.first(where: { $0.hasPrefix("--genre=") }) { q.genres = [String(g.dropFirst(8))] }
        if let k = rest.first(where: { $0.hasPrefix("--kind=") }), let kind = ItemKind(rawValue: String(k.dropFirst(7))) { q.kinds = [kind] }
        let page = try await c.items(q)
        out("total=\(page.total) page=\(page.items.count)")
        for m in page.items { out("  \(line(m))") }
        q.start = 10
        let p2 = try await c.items(q)
        out("page 2: \(p2.items.count), overlaps page 1: \(Set(p2.items.map(\.ref)).intersection(page.items.map(\.ref)).count)")
    case "seasons":
        let (c, id) = try resolve(rest.first)
        for s in try await c.seasons(seriesId: id) { out("  \(line(s))") }
    case "episodes":
        let (c, id) = try resolve(rest.first)
        let eps = try await c.episodes(seriesId: id, seasonId: rest.dropFirst().first)
        out("episodes=\(eps.count)")
        for e in eps.prefix(5) {
            let img = c.imageURL(for: e, kind: .primary, maxWidth: 300)?.absoluteString ?? "no image"
            out("  \(line(e)) runtime=\(fmtTime(e.runtime)) img=\(img)")
        }
    case "children":
        let (c, id) = try resolve(rest.first)
        let ch = try await c.children(of: id)
        out("children=\(ch.count)")
        for m in ch.prefix(10) { out("  \(line(m))") }
    case "similar":
        let (c, id) = try resolve(rest.first)
        let s = try await c.similar(to: id)
        out("similar=\(s.count)")
        for m in s.prefix(5) { out("  \(line(m))") }
    case "genres":
        let (c, id) = rest.isEmpty ? (clients().first!, "") : try resolve(rest.first)
        let g = try await c.genres(parentId: id.isEmpty ? nil : id)
        out("genres=\(g.count): \(g.prefix(20))")
    case "nextup":
        for c in clients() {
            let n = try await c.nextUp(seriesId: rest.first)
            out("\(c.account.name): nextUp=\(n.count)")
            for m in n.prefix(5) { out("  \(line(m))") }
        }
    case "live":
        for c in clients() {
            let ch = try await c.liveChannels()
            out("\(c.account.name): channels=\(ch.count)")
            if !ch.isEmpty {
                let g = try await c.guide(channelIds: ch.prefix(3).map(\.ref.itemId), from: Date(), to: Date().addingTimeInterval(3 * 3600))
                out("  programs (3 channels, 3 h)=\(g.count)")
            }
        }
    case "played", "favorite":
        // played|favorite <serverId/itemId> on|off
        let (c, id) = try resolve(rest.first)
        let on = rest.dropFirst().first != "off"
        if cmd == "played" { try await c.setPlayed(id, on) } else { try await c.setFavorite(id, on) }
        let m = try await c.item(id)
        out("\(cmd)=\(on) → played=\(m.user.played) favorite=\(m.user.favorite)")
    case "cache":
        let cache = MediaCache.shared
        let c = clients().first
        if let c {
            let libs = try await c.libraries()
            cache.store(libs, key: "\(c.account.id)/libraries")
            cache.flush()
            cache.purgeMemory()
            let t0 = Date()
            let back = cache.value([Library].self, key: "\(c.account.id)/libraries")
            out("cache: stored \(libs.count) libraries, read back \(back?.count ?? -1) from disk in \(String(format: "%.2f", Date().timeIntervalSince(t0) * 1000)) ms, age=\(String(format: "%.1f", cache.age(key: "\(c.account.id)/libraries") ?? -1))s, size=\(cache.sizeOnDisk) bytes")
        }
    case "plex-pin":
        // Live check of the plex.tv PIN endpoints (no account needed): create a PIN, poll it once.
        let pin = try await PlexSignIn.requestPin()
        out("pin id=\(pin.id) code length=\(pin.code.count) expires=\(pin.expiresAt.map { "\($0)" } ?? "-")")
        out("auth url host=\(pin.authURL.host ?? "-") has clientID=\(pin.authURL.absoluteString.contains("clientID="))")
        let token = try await PlexSignIn.poll(pin)
        out("poll: \(token == nil ? "pending (expected)" : "token received")")
    case "try":
        // try <url> <user> [password] — detect kind, sign in WITHOUT saving, exercise the client.
        guard rest.count >= 2 else { throw MediaServerError.badURL("try <url> <user> [password]") }
        guard let kind = await ServerDetection.detectKind(url: rest[0]) else { throw MediaServerError.unsupported("无法识别服务器") }
        let auth = EmbyAuthenticator(kind: kind)
        let (account, token) = try await auth.signIn(url: rest[0], user: rest[1], password: rest.count > 2 ? rest[2] : "")
        let c: any MediaServerClient = EmbyClient(account: account, token: token)
        out("signed in: \(kind.displayName) \(account.name) user=\(account.userName ?? "?")")
        let libs = try await c.libraries()
        out("libraries=\(libs.count): \(libs.map { "\($0.name)[\($0.collectionType ?? "-")]" })")
        let secs = try await c.homeSections()
        out("home: \(secs.map { "\($0.title)=\($0.items.count)" })")
        if let lib = libs.first(where: { $0.collectionType == "movies" }) {
            let page = try await c.items(ItemQuery(parentId: lib.itemId, kinds: [.movie], sort: .title, limit: 5))
            out("movies total=\(page.total): \(page.items.map(\.title))")
            if let m = page.items.first {
                let d = try await c.item(m.ref.itemId)
                out("detail: \(line(d)) people=\(d.people.count) providerIds=\(d.providerIds.keys.sorted()) \(d.width ?? 0)x\(d.height ?? 0) hdr=\(d.isHDR)")
                let p = try await c.playbackSource(for: d, startPosition: nil, audioStream: nil, subtitleStream: nil)
                out("playback url=\(p.url.absoluteString) direct=\(p.isDirectPlay) streams=\(p.streams.count) ext-subs=\(p.streams.filter(\.isExternal).count) chapters=\(p.chapters.count) markers=\(p.markers.map(\.kind.rawValue))")
                var r = URLRequest(url: p.url); r.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
                if let (_, resp) = try? await URLSession.shared.data(for: r) { out("stream check: HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)") }
                await c.report(.started, source: p, position: 0, paused: false)
                await c.report(.progress, source: p, position: 30, paused: false)
                await c.report(.stopped, source: p, position: 30, paused: false)
                out("after report: position=\(fmtTime(try await c.item(m.ref.itemId).user.position))")
                try await c.setFavorite(m.ref.itemId, true)
                let fav = try await c.item(m.ref.itemId).user.favorite
                try await c.setFavorite(m.ref.itemId, false)
                out("favorite round-trip: \(fav) → \(try await c.item(m.ref.itemId).user.favorite)")
            }
        }
        if let tv = libs.first(where: { $0.collectionType == "tvshows" }) {
            let page = try await c.items(ItemQuery(parentId: tv.itemId, kinds: [.series], limit: 1))
            if let s = page.items.first {
                let seasons = try await c.seasons(seriesId: s.ref.itemId)
                let eps = try await c.episodes(seriesId: s.ref.itemId, seasonId: seasons.first?.ref.itemId)
                out("series \(s.title): seasons=\(seasons.count) episodes(s1)=\(eps.count) first=\(eps.first.map(line) ?? "-")")
                if let e = eps.first {
                    out("  episode img=\(c.imageURL(for: e, kind: .primary, maxWidth: 300)?.absoluteString ?? "-") backdrop(fallback)=\(c.imageURL(for: e, kind: .backdrop, maxWidth: 300)?.absoluteString ?? "-")")
                    let p = try await c.playbackSource(for: e, startPosition: nil, audioStream: nil, subtitleStream: nil)
                    out("  episode markers=\(p.markers.map { "\($0.kind.rawValue) \(fmtTime($0.start))–\(fmtTime($0.end))" }) chapters=\(p.chapters.count)")
                }
            }
        }
        if let music = libs.first(where: { $0.collectionType == "music" }) {
            let albums = try await c.items(ItemQuery(parentId: music.itemId, kinds: [.musicAlbum], limit: 3))
            out("music albums total=\(albums.total): \(albums.items.map { "\($0.title)/\($0.albumArtist ?? "-")" })")
            if let a = albums.items.first {
                let tracks = try await c.children(of: a.ref.itemId)
                out("  tracks=\(tracks.count) first=\(tracks.first.map { "\(line($0)) artists=\($0.artists)" } ?? "-")")
            }
        }
        let found = try await c.search(rest.count > 3 ? rest[3] : "the", limit: 20)
        out("search: \(found.count) \(Dictionary(grouping: found, by: \.kind).map { "\($0.key.rawValue)=\($0.value.count)" }.sorted())")
        out("genres=\(try await c.genres(parentId: nil).count) live=\(try await c.liveChannels().count) nextUp=\(try await c.nextUp(seriesId: nil).count)")
    default:
        out("unknown command \(cmd)")
    }
}

let args = Array(CommandLine.arguments.dropFirst())
do { try await run(args) } catch { out("error: \(error.localizedDescription)"); exit(1) }
