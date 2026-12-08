import Foundation
import Network
import Observation
import ArohaCore
import ArohaPlayer
import ArohaPluginSDK

/// 一起看: one room at a time. The host opens it on the LAN (Bonjour) or on a WebSocket relay; everyone may drive
/// (play / pause / seek / speed / a new item); the host's heartbeat every 2 s keeps guests within ~1 s.
@MainActor @Observable
final class WatchTogetherRoom {
    static let pluginId = "aroha.watch-together"
    static let shared = WatchTogetherRoom()

    struct Peer: Identifiable, Hashable { var id: String; var name: String; var host: Bool }
    enum Phase: Equatable { case idle, connecting, inRoom, failed(String) }

    private(set) var phase: Phase = .idle
    private(set) var code: String?
    private(set) var isHost = false
    private(set) var viaRelay = false
    private(set) var peers: [Peer] = []
    private(set) var lanRooms: [WTBrowser.Room] = []
    /// Last notable thing ("小明 暂停了", "已同步到 12:03").
    private(set) var notice: String?
    var panelOpen = false

    let myId = UUID().uuidString
    var myName: String {
        get {
            let s = PluginSettings(pluginId: Self.pluginId).string("name")
            return (s?.isEmpty == false ? s : nil) ?? Host.current().localizedName ?? "Aroha"
        }
        set { PluginSettings(pluginId: Self.pluginId).set("name", newValue) }
    }
    var relayURL: String {
        get { PluginSettings(pluginId: Self.pluginId).string("relay") ?? "" }
        set { PluginSettings(pluginId: Self.pluginId).set("relay", newValue) }
    }

    @ObservationIgnored private var links: [UUID: WTLink] = [:]
    /// Which peer each LAN link carries (host side), for `bye` when it drops.
    @ObservationIgnored private var linkPeer: [UUID: String] = [:]
    @ObservationIgnored private var listener: WTListener?
    @ObservationIgnored private var browser: WTBrowser?
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    @ObservationIgnored private var suppressUntil = Date.distantPast
    /// The room's item as last applied (its key on the sender's server) and our copy of it.
    @ObservationIgnored private var appliedMediaKey: String?
    @ObservationIgnored private var appliedLocalKey: String?
    @ObservationIgnored private var pendingState: WTMessage?
    @ObservationIgnored private var observer: UUID?

    var inRoom: Bool { phase == .inRoom }
    var player: PlayerModel { PlayerModel.shared }

    private init() {}

    // MARK: Plugin lifecycle

    func attach(_ context: PluginContext) {
        context.onPlayback { [weak self] in self?.local($0) }
    }

    func detach() {
        leave()
        stopBrowsing()
    }

    // MARK: Rooms

    static func newCode() -> String {
        let chars = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<6).map { _ in chars.randomElement()! })
    }

    func startBrowsing() {
        guard browser == nil else { return }
        let b = WTBrowser()
        b.onRooms = { rooms in Task { @MainActor in WatchTogetherRoom.shared.lanRooms = rooms } }
        b.start()
        browser = b
    }

    func stopBrowsing() {
        browser?.stop()
        browser = nil
        lanRooms = []
    }

    /// Opens a room on the LAN (and on the relay when one is set and `relay` is true).
    func create(relay: Bool) {
        leave()
        let code = Self.newCode()
        self.code = code
        isHost = true
        peers = [Peer(id: myId, name: myName, host: true)]
        if relay {
            connectRelay(code: code)
        } else {
            let l = WTListener()
            l.onLink = { link in Task { @MainActor in WatchTogetherRoom.shared.accept(link) } }
            l.onState = { error in Task { @MainActor in
                if let error { WatchTogetherRoom.shared.fail(error) } else { WatchTogetherRoom.shared.phase = .inRoom }
            } }
            do {
                try l.start(name: "\(myName) 的房间 · \(code)")
                listener = l
                phase = .connecting
            } catch {
                fail("无法在局域网开放房间：\(error.localizedDescription)")
                return
            }
        }
        startHeartbeat()
        Log.info("watch", "room \(code) created (\(relay ? "relay" : "lan"))")
    }

    func join(_ room: WTBrowser.Room) {
        leave()
        isHost = false
        code = room.name.components(separatedBy: " · ").last
        phase = .connecting
        peers = [Peer(id: myId, name: myName, host: false)]
        let link = WTLink(connection: NWConnection(to: room.endpoint, using: .tcp))
        wire(link)
        link.onReady = { l in
            Task { @MainActor in
                let r = WatchTogetherRoom.shared
                r.phase = .inRoom
                r.send(r.hello(reply: false), to: l)
            }
        }
        links[link.id] = link
        link.start()
    }

    func join(code raw: String) {
        let code = raw.uppercased().filter { $0.isLetter || $0.isNumber }
        guard code.count >= 4 else { fail("房间码不对"); return }
        leave()
        isHost = false
        self.code = code
        peers = [Peer(id: myId, name: myName, host: false)]
        connectRelay(code: code)
    }

    private func connectRelay(code: String) {
        let base = relayURL.trimmingCharacters(in: .whitespaces)
        guard var c = URLComponents(string: base), c.scheme == "ws" || c.scheme == "wss" else {
            fail("请先在模块设置里填写中继地址（ws:// 或 wss://）")
            return
        }
        c.queryItems = (c.queryItems ?? []) + [URLQueryItem(name: "room", value: code)]
        guard let url = c.url else { fail("中继地址无效"); return }
        viaRelay = true
        phase = .connecting
        let link = WTLink(socket: URLSession.shared.webSocketTask(with: url))
        wire(link)
        link.onReady = { l in
            Task { @MainActor in
                let r = WatchTogetherRoom.shared
                r.phase = .inRoom
                r.send(r.hello(reply: false), to: l)
            }
        }
        links[link.id] = link
        link.start()
    }

    func leave() {
        if !links.isEmpty { broadcast(WTMessage(t: "bye", from: myId)) }
        for l in links.values { l.onClose = nil; l.cancel() }
        links = [:]
        linkPeer = [:]
        listener?.stop()
        listener = nil
        heartbeat?.cancel()
        heartbeat = nil
        phase = .idle
        code = nil
        isHost = false
        viaRelay = false
        peers = []
        notice = nil
        appliedMediaKey = nil
        appliedLocalKey = nil
        pendingState = nil
    }

    private func fail(_ message: String) {
        leave()
        phase = .failed(message)
    }

    private func accept(_ link: WTLink) {
        wire(link)
        links[link.id] = link
        link.start()
    }

    private func wire(_ link: WTLink) {
        link.onMessage = { l, data in
            guard let m = WTMessage.decode(data) else { return }
            Task { @MainActor in WatchTogetherRoom.shared.receive(m, via: l) }
        }
        link.onClose = { l, reason in
            Task { @MainActor in WatchTogetherRoom.shared.closed(l, reason: reason) }
        }
    }

    private func closed(_ link: WTLink, reason: String?) {
        guard links.removeValue(forKey: link.id) != nil else { return }
        if isHost, !viaRelay {
            if let peer = linkPeer.removeValue(forKey: link.id) {
                peers.removeAll { $0.id == peer }
                broadcast(WTMessage(t: "bye", from: peer))
            }
        } else {
            // A guest's only link (the host or the relay) is gone.
            fail(reason ?? (viaRelay ? "和中继的连接断开了" : "房主已关闭房间"))
        }
    }

    // MARK: Messages

    private func hello(reply: Bool) -> WTMessage {
        WTMessage(t: "hello", from: myId, name: myName, host: isHost, reply: reply)
    }

    private func send(_ m: WTMessage, to link: WTLink) {
        var m = m
        m.room = m.room ?? code
        link.send(m.encoded())
    }

    /// To everyone (the host fans out to its guests; a guest's single link is the host or the relay).
    private func broadcast(_ m: WTMessage, except: UUID? = nil) {
        var m = m
        m.room = m.room ?? code
        let data = m.encoded()
        for (id, l) in links where id != except { l.send(data) }
    }

    private func receive(_ m: WTMessage, via link: WTLink) {
        guard m.from != myId else { return }
        // The LAN host relays each guest's messages to the other guests.
        if isHost, !viaRelay {
            if m.t == "hello", linkPeer[link.id] == nil { linkPeer[link.id] = m.from }
            broadcast(m, except: link.id)
        }
        switch m.t {
        case "hello":
            if let i = peers.firstIndex(where: { $0.id == m.from }) {
                peers[i].name = m.name ?? peers[i].name
            } else {
                peers.append(Peer(id: m.from, name: m.name ?? "访客", host: m.host ?? false))
                if m.reply != true { notice = "\(m.name ?? "访客") 加入了房间" }
            }
            if m.reply != true {
                // Introduce ourselves back; the host also hands over what plays now.
                let back = hello(reply: true)
                if isHost, !viaRelay { send(back, to: link) } else { broadcast(back) }
                if isHost, let s = currentState(action: "load") {
                    if !viaRelay { send(s, to: link) } else { broadcast(s) }
                }
            }
        case "bye":
            let gone = peers.first { $0.id == m.from }
            peers.removeAll { $0.id == m.from }
            if gone?.host == true, !isHost { fail("房主已关闭房间"); return }
            if let gone { notice = "\(gone.name) 离开了房间" }
        case "state":
            apply(m)
        default:
            break
        }
    }

    // MARK: Sync

    private func media(of item: MediaItem) -> WTMedia {
        WTMedia(serverId: item.ref.serverId, itemId: item.ref.itemId, kind: item.kind.rawValue, title: item.title,
                seriesTitle: item.seriesTitle, season: item.parentIndex, episode: item.index, year: item.year,
                providerIds: item.providerIds.isEmpty ? nil : item.providerIds)
    }

    private func currentState(action: String) -> WTMessage? {
        guard player.isActive else { return nil }
        return WTMessage(t: "state", from: myId, name: myName, media: player.request?.item.map(media(of:)),
                         position: player.position, paused: player.isPaused, speed: player.speed,
                         at: Date().timeIntervalSince1970, action: action)
    }

    private func startHeartbeat() {
        heartbeat?.cancel()
        heartbeat = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, self.inRoom, self.isHost, !self.links.isEmpty else { continue }
                if let s = self.currentState(action: "sync"), !self.player.isPaused { self.broadcast(s) }
            }
        }
    }

    /// A local player event: tell the room, unless it is the echo of applying the room's state.
    private func local(_ event: PlaybackEvent) {
        guard inRoom, !links.isEmpty else { return }
        if case .started(let request, _) = event, let item = request.item {
            let key = media(of: item).key
            if let pending = pendingState, key == appliedLocalKey {
                // The room's item just opened here: land on the room's position.
                pendingState = nil
                apply(pending, loaded: true)
                return
            }
            if key == appliedLocalKey { return }
            appliedMediaKey = key
            appliedLocalKey = key
            if let s = currentState(action: "load") { broadcast(s) }
            return
        }
        guard Date() >= suppressUntil else { return }
        let action: String
        switch event {
        case .paused(let p): action = p ? "pause" : "play"
        case .seeked: action = "seek"
        case .speedChanged: action = "speed"
        default: return
        }
        if let s = currentState(action: action) { broadcast(s) }
    }

    private func isCurrent(_ m: WTMedia) -> Bool {
        guard let cur = player.request?.item.map(media(of:))?.key else { return false }
        return cur == m.key || (m.key == appliedMediaKey && cur == appliedLocalKey)
    }

    private func expected(_ m: WTMessage) -> Double {
        let pos = m.position ?? 0
        guard m.paused == false, let at = m.at else { return pos }
        let lag = max(0, min(5, Date().timeIntervalSince1970 - at))
        return pos + lag * (m.speed ?? 1)
    }

    private func apply(_ m: WTMessage, loaded: Bool = false) {
        let who = m.name ?? "对方"
        // A different item: find our copy and open it; the position follows on `.started`.
        if let media = m.media, !loaded, !isCurrent(media) {
            // Already opening it: keep the newest state for when it starts.
            if media.key == appliedMediaKey, pendingState != nil { pendingState = m; return }
            appliedMediaKey = media.key
            appliedLocalKey = nil
            pendingState = m
            notice = "正在打开「\(media.seriesTitle ?? media.title)」…"
            Task { @MainActor in
                guard let item = await WatchTogetherResolver.resolve(media) else {
                    self.notice = "你的媒体库里没有「\(media.seriesTitle ?? media.title)」"
                    self.pendingState = nil
                    return
                }
                guard self.appliedMediaKey == media.key else { return }
                self.appliedLocalKey = item.id
                self.suppressUntil = Date().addingTimeInterval(3)
                do { try await PlaybackLauncher.shared.play(item, resume: false) } catch {
                    self.notice = "打不开：\(error.localizedDescription)"
                }
            }
            return
        }
        guard player.isActive else { return }
        suppressUntil = Date().addingTimeInterval(1.2)
        if let speed = m.speed, abs(speed - player.speed) > 0.01 { player.setSpeed(speed) }
        if let paused = m.paused, paused != player.isPaused {
            paused ? player.pause() : player.play()
            if m.action == "pause" || m.action == "play" { notice = "\(who) \(paused ? "暂停了" : "继续播放")" }
        }
        let target = expected(m)
        let drift = abs(player.position - target)
        // Explicit seeks land exactly; the heartbeat only corrects drift past a second.
        let threshold = m.action == "sync" ? 1.0 : 0.4
        if drift > threshold {
            player.seek(to: target)
            if m.action == "seek" { notice = "\(who) 跳到了 \(Self.clock(target))" }
        }
    }

    static func clock(_ s: Double) -> String {
        let t = Int(max(0, s))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%02d:%02d", t / 60, t % 60)
    }
}

/// Finds this library's copy of a room's item: the same server item, else a series / movie by provider ids or title.
@MainActor
enum WatchTogetherResolver {
    static func resolve(_ m: WTMedia) async -> MediaItem? {
        let servers = ServerManager.shared
        if let c = servers.client(m.serverId), let item = try? await c.item(m.itemId) { return item }
        let isEpisode = m.kind == ItemKind.episode.rawValue
        let name = isEpisode ? (m.seriesTitle ?? m.title) : m.title
        for client in servers.allClients {
            guard let hits = try? await client.search(name, limit: 20) else { continue }
            if isEpisode {
                for series in hits.filter({ $0.kind == .series }).sorted(by: { a, _ in a.title == name }) {
                    guard let eps = try? await client.episodes(seriesId: series.ref.itemId, seasonId: nil) else { continue }
                    if let e = eps.first(where: { ($0.parentIndex ?? 1) == (m.season ?? 1) && $0.index == m.episode }) { return e }
                }
            } else {
                let movies = hits.filter { $0.kind == .movie || $0.kind == .video }
                let ids = m.providerIds ?? [:]
                if let byId = movies.first(where: { item in ids.contains { k, v in item.providerIds[k] == v } }) { return byId }
                if let byTitle = movies.first(where: { $0.title == m.title && (m.year == nil || $0.year == m.year) }) { return byTitle }
            }
        }
        return nil
    }
}
