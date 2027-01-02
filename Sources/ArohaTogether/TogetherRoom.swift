#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Observation
import ArohaCore
import ArohaPlayer
import ArohaPluginSDK

/// The room this device is in, for every view of the module.
@MainActor @Observable
public final class TogetherRoom {
    public static let shared = TogetherRoom()
    public static let pluginID = "aroha.watch-together"
    public static let limit = 4

    public struct Notice: Identifiable, Equatable {
        public let id: Int
        public let text: String
    }

    /// A notice that stays, to be read between the lines of the conversation.
    public struct Event: Identifiable, Equatable {
        public let id: Int
        public var text: String
        /// The newest line of the conversation then.
        let after: String?
    }

    public enum Lookup: Equatable {
        case searching
        case ask(TogetherCandidate)
        case missing(WatchMedia)
    }

    /// nil while alone. Views read members, chat, state, phase, asksToSkip, missing and offset from it.
    public private(set) var party: WatchParty?
    /// Talking to the others. nil while alone.
    public private(set) var voice: TogetherVoice?
    /// One line at a time in the notice place; it goes away by itself.
    public private(set) var notice: Notice?
    /// The last hundred.
    public private(set) var events: [Event] = []
    /// The newest line of the conversation that was on screen.
    private var seen: String?
    public var hasUnread: Bool { party?.chat.last.map { !$0.isMine && $0.id != seen } ?? false }
    /// The conversation is on screen.
    public func see() {
        let newest = party?.chat.last?.id
        if seen != newest { seen = newest }
    }
    /// Set while the room's episode is not open here and something has to happen.
    public private(set) var lookup: Lookup?
    /// Whose connection broke a moment ago. Most are back within seconds, on the same seat.
    private(set) var away: [WatchParty.Member] = []

    public var isPanelOpen = false {
        didSet { if isPanelOpen != oldValue { PlayerModel.shared.holdControls("aroha.together.panel", isPanelOpen) } }
    }
    public var isTyping = false
    /// The conversation next to the bar, while no film is on screen.
    public var isChatOpen = false
    /// A link was opened: the join window shows while this is set.
    public var invitation: WatchInvite?

    @ObservationIgnored let settings = PluginSettings(pluginId: TogetherRoom.pluginID)
    /// Tests stand in for the network and the clipboard here.
    @ObservationIgnored var makeParty: @MainActor (WatchInvite, String, any WatchPlayer) -> WatchParty = {
        WatchParty(invite: $0, name: $1, player: $2)
    }
    @ObservationIgnored var makeVoice: TogetherVoice.Factory = TogetherVoice.component
    @ObservationIgnored var copyText: (String) -> Void = {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString($0, forType: .string)
        #else
        UIPasteboard.general.string = $0
        #endif
    }
    /// The window where a file is picked for the room, if the app has one, is no longer needed.
    @ObservationIgnored public var closeFileChooser: @MainActor () -> Void = {}
    @ObservationIgnored private var player: RoomPlayer?
    @ObservationIgnored private var search: Task<Void, Never>?
    /// Counts searches, so that one that is over cannot say anything any more.
    @ObservationIgnored private var searchID = 0
    /// What else could be the room's episode, after the one being asked about.
    @ObservationIgnored private var candidates: [TogetherCandidate] = []
    /// The room's episode that all this is about.
    @ObservationIgnored private var wanted: WatchMedia?
    @ObservationIgnored private var noticeEnd: Task<Void, Never>?
    @ObservationIgnored private var noticed: (id: Int, seat: Int?, at: ContinuousClock.Instant)?
    /// Who is here and has been announced. nil until the first welcome: whoever is there then was there before.
    @ObservationIgnored private var known: [Int: WatchParty.Member]?
    /// How long somebody counts as away before they have left, and the wait for each of them.
    @ObservationIgnored var patience = Duration.seconds(10)
    @ObservationIgnored private var departures: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var lost = 0
    @ObservationIgnored private var film: WatchMedia?

    public var isInRoom: Bool { party != nil }
    /// In a room, and no film on screen.
    public var showsBar: Bool { isInRoom && !(PlayerModel.shared.isActive && !PlayerModel.shared.isAudioOnly) }

    /// Everyone to show, by seat, also those who are only away.
    public var people: [WatchParty.Member] {
        let here = (party?.members ?? []).filter { !isAway($0.seat) }
        return away.isEmpty ? here : (here + away).sorted { $0.seat < $1.seat }
    }
    public func isAway(_ seat: Int) -> Bool { away.contains { $0.seat == seat } }

    // MARK: Settings

    /// What friends see. Set it when editing ends, not with every key.
    public var name: String {
        get { settings.string("name").flatMap { $0.isEmpty ? nil : $0 } ?? Self.ownName }
        set {
            settings.set("name", newValue.trimmingCharacters(in: .whitespacesAndNewlines))
            party?.name = name
        }
    }
    private static var ownName: String {
        #if os(macOS)
        NSFullUserName()
        #else
        UIDevice.current.name
        #endif
    }
    /// Until a room was made or joined once.
    public var needsName: Bool { !settings.bool("named") }

    /// `host` or `host:port`; empty = the public server.
    public var server: String {
        get { settings.string("server") ?? "" }
        set { settings.set("server", newValue.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    // MARK: Coming and going

    /// True when it was a link to a room, good or broken.
    public func open(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "aroha", url.host()?.lowercased() == "watch" else { return false }
        if let invite = WatchInvite(url.absoluteString) {
            if party?.invite == invite { returnToFilm() } else { invitation = invite }
        } else {
            PluginHost.shared.toast = "邀请链接不完整，请让朋友重新复制"
        }
        return true
    }

    /// The link to the room, which is made first if there is none, with what is playing. nil when the server's address is wrong.
    public func invite() -> URL? {
        let isNew = party == nil
        if isNew {
            guard let invite = server.isEmpty ? WatchInvite() : WatchInvite(host: server) else {
                PluginHost.shared.toast = "模块设置里的服务器地址不对"
                return nil
            }
            enter(invite)
        }
        guard let party else { return nil }
        // Also for whoever came into an empty room with a film of their own, but not before the room has answered.
        if party.state == nil, isNew || party.phase == .connected { player?.share() }
        return party.invite.webURL
    }

    public func copyInvitation() {
        guard let url = invite() else { return }
        copyText(url.absoluteString)
        PluginHost.shared.toast = "邀请链接已复制"
    }

    public func join(_ invite: WatchInvite) {
        invitation = nil
        if party?.invite == invite { return }
        leave()
        let host = PluginHost.shared
        if !host.isEnabled(Self.pluginID) { host.setEnabled(Self.pluginID, true) }
        enter(invite)
    }

    private func enter(_ invite: WatchInvite) {
        if needsName {
            // Kept from now on, also when the account or the device is renamed.
            let own = name
            name = own
            settings.set("named", true)
        }
        let player = RoomPlayer()
        let party = makeParty(invite, name, player)
        player.party = party
        player.describe = { TogetherMatch.media(for: $0) }
        player.describeFile = { TogetherMatch.media(forFile: $0) }
        player.find = { [weak self] in self?.look(for: $0) }
        player.showFailed = { [weak self] media, _ in self?.miss(media) }
        player.findIsOver = { [weak self] in self?.endLookup() }
        party.onOperation = { [weak self] in self?.tell($0, $1, $2) }
        self.player = player
        self.party = party
        voice = TogetherVoice(party: party, component: makeVoice)
        known = nil
        lost = 0
        film = nil
        events = []
        seen = nil
        PlayerModel.shared.returnKey = { [weak self] in
            guard let self, isInRoom, !isTyping else { return false }
            isTyping = true
            return true
        }
        player.attach()
        party.join()
        watch(party)
    }

    /// The one way out: by the button, when the room has ended, into another room, with the module and with the app.
    /// Closing the voice is what shuts the microphone; the end of the connection alone would leave it open for a while.
    public func leave() {
        guard let party else { return }
        voice?.close()
        // Lets go of the player.
        party.leave()
        player?.detach()
        endLookup()
        ChatDraft.shared.text = ""
        PlayerModel.shared.returnKey = nil
        self.party = nil
        voice = nil
        player = nil
        isTyping = false
        isPanelOpen = false
        isChatOpen = false
        noticeEnd?.cancel()
        notice = nil
        events = []
        for wait in departures.values { wait.cancel() }
        departures = [:]
        away = []
    }

    // MARK: The same episode

    private func look(for media: WatchMedia) {
        endLookup()
        wanted = media
        let chosen = player?.file, hasServers = !ServerManager.shared.accounts.isEmpty
        guard chosen != nil || hasServers else { return miss(media) }
        let mine = searchID
        search = Task { [weak self] in
            // The next file of the same folder needs no question.
            var file: URL?
            if let chosen { file = await TogetherMatch.file(for: media, beside: chosen.url, chosenFor: chosen.media) }
            guard let self, searchID == mine else { return }
            if let file {
                endLookup()
                player?.show(media, file: file)
                return
            }
            guard hasServers else { return miss(media) }
            // Usually found before anyone could read that it is being looked for.
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                if self.searchID == mine { self.lookup = .searching }
            }
            let found = await TogetherMatch.find(media)
            guard searchID == mine else { return }
            switch found {
            case .same(let item): show(media, item)
            case .perhaps(let list):
                searchID += 1
                candidates = list
                askNext(media)
            case .none: miss(media)
            }
        }
    }

    private func show(_ media: WatchMedia, _ item: MediaItem) {
        endLookup()
        player?.show(media, item: item)
    }

    private func askNext(_ media: WatchMedia) {
        if candidates.isEmpty { miss(media) } else { lookup = .ask(candidates.removeFirst()) }
    }

    /// Nobody has to wait while the viewer decides what to do about it.
    private func miss(_ media: WatchMedia) {
        searchID += 1
        lookup = .missing(media)
        player?.giveUp()
    }

    private func endLookup() {
        searchID += 1
        search?.cancel()
        search = nil
        candidates = []
        lookup = nil
        closeFileChooser()
    }

    /// Nil when the room has moved on from what is being asked about: an old answer must not pull everyone back.
    private var asking: WatchMedia? {
        guard let wanted, let room = party?.state?.media, room.isSame(as: wanted) else { return nil }
        return room
    }

    public func accept(_ candidate: TogetherCandidate) {
        guard let media = asking else { return endLookup() }
        show(media, candidate.item)
    }

    /// The next candidate, then `.missing`.
    public func reject() {
        guard let media = asking else { return endLookup() }
        askNext(media)
    }

    /// `media`: what the file was picked for. The room may have moved on while the file window was open.
    public func chooseFile(_ url: URL, for media: WatchMedia? = nil) {
        guard let room = party?.state?.media else { return }
        if let media, !media.isSame(as: room) {
            PluginHost.shared.toast = "大家已经换到别的一集了"
            return
        }
        endLookup()
        player?.show(room, file: url)
    }

    public func onlyChat() {
        endLookup()
        player?.giveUp()
        if showsBar { isChatOpen = true }
    }

    public func returnToFilm() { player?.returnToFilm() }

    /// The room has an episode to go to. After "先只聊天" this brings the question back.
    public var canReturnToFilm: Bool { party?.state != nil && lookup == nil }

    // MARK: "和朋友对不上？"

    /// +0.1 puts my copy 0.1 s further into the film, so I see a scene sooner than my friends.
    public func shift(by seconds: Double) {
        guard let party else { return }
        party.offset = min(max(((party.offset + seconds) * 10).rounded() / 10, -60), 60)
    }

    public func resetShift() { party?.offset = 0 }

    // MARK: Notices

    private func watch(_ party: WatchParty) {
        withObservationTracking {
            _ = (party.phase, party.members, party.lostOperations, party.state?.media)
        } onChange: { [weak self, weak party] in
            Task { @MainActor in
                guard let self, let party, self.party === party else { return }
                self.look(at: party)
                if self.party === party { self.watch(party) }
            }
        }
    }

    private func look(at party: WatchParty) {
        if case .ended(let reason) = party.phase {
            leave()
            PluginHost.shared.toast = switch reason {
            case .full: "房间满了，最多 \(Self.limit) 个人"
            case .tooFast: "操作太频繁，已离开房间"
            case .refused: "连不上房间"
            }
            return
        }
        if party.lostOperations > lost {
            lost = party.lostOperations
            say("刚才的操作没有送到", seat: nil)
        }
        if party.phase == .connected { greet(party.members.filter { !$0.isMe }) }
        if let media = party.state?.media { follow(media) }
        // The room came back to what is open here.
        if search != nil || lookup != nil, let media = party.state?.media, player?.watchSnapshot.media?.isSame(as: media) == true { endLookup() }
    }

    /// Comes from the notice of who opened it or from the room's state, whichever is first.
    private func follow(_ media: WatchMedia) {
        guard film?.isSame(as: media) != true else { return }
        // Another show: what was set against the last one is void.
        if let film, !Self.isSameShow(film, media) { resetShift() }
        film = media
    }

    private func greet(_ others: [WatchParty.Member]) {
        guard var known else { return self.known = Dictionary(uniqueKeysWithValues: others.map { ($0.seat, $0) }) }
        for (seat, member) in known where !others.contains(where: { $0.seat == seat }) {
            known[seat] = nil
            wait(for: member)
        }
        for member in others {
            if let before = known[member.seat] {
                if !member.name.isEmpty || before.name.isEmpty { known[member.seat] = member }
            } else if !member.name.isEmpty {
                // Only now is it clear whether it is somebody new.
                known[member.seat] = member
                let gone = away.first { $0.seat == member.seat }
                stopWaiting(for: member.seat)
                if let gone, gone.name != member.name {
                    say("\(Self.called(gone.name)) 离开了，\(member.name) 加入了", seat: member.seat)
                } else if gone == nil {
                    say("\(member.name) 加入了", seat: member.seat)
                }
            }
        }
        self.known = known
    }

    private func wait(for member: WatchParty.Member) {
        stopWaiting(for: member.seat)
        away.append(member)
        departures[member.seat] = Task { [weak self, patience] in
            try? await Task.sleep(for: patience)
            guard !Task.isCancelled, let self else { return }
            stopWaiting(for: member.seat)
            say("\(Self.called(member.name)) 离开了", seat: member.seat)
        }
    }

    private func stopWaiting(for seat: Int) {
        departures.removeValue(forKey: seat)?.cancel()
        if isAway(seat) { away.removeAll { $0.seat == seat } }
    }

    private static func called(_ name: String) -> String { name.isEmpty ? "朋友" : name }

    /// Seasons may have titles of their own, and friends other names for the same show.
    private static func isSameShow(_ one: WatchMedia, _ other: WatchMedia) -> Bool {
        if let a = one.bangumi, let b = other.bangumi { return a.subject == b.subject }
        if case .tv(let a, _, _) = one.tmdb, case .tv(let b, _, _) = other.tmdb { return a == b }
        return one.title == other.title
    }

    private func tell(_ seat: Int, _ change: Set<WatchRoomState.Change>, _ state: WatchRoomState) {
        let text = Self.sentence(change, state, before: film)
        if change.contains(.media) { follow(state.media) }
        if let text { say("\(Self.called(party?.members.first { $0.seat == seat }?.name ?? "")) \(text)", seat: seat) }
    }

    /// nil: nothing worth a line, such as opening what everyone has open already.
    static func sentence(_ change: Set<WatchRoomState.Change>, _ state: WatchRoomState, before: WatchMedia?) -> String? {
        if change.contains(.media), before?.isSame(as: state.media) != true {
            if let episode = state.media.episode, before.map({ isSameShow($0, state.media) }) ?? true { return "换到第 \(episode) 集" }
            return "换到《\(state.media.title)》" + (state.media.episode.map { "第 \($0) 集" } ?? "")
        }
        if change.contains(.position) { return "跳到 \(time(state.position))" }
        if change.contains(.paused) { return state.paused ? "暂停了" : "继续播放" }
        if change.contains(.speed) { return "换成 \(state.speed.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))) 倍速" }
        return nil
    }

    private static func time(_ seconds: Double) -> String {
        let s = Int(max(0, seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    private func say(_ text: String, seat: Int?) {
        let now = ContinuousClock.now
        // Dragging a slider makes many in a row: one line that changes, not many lines.
        let goesOn = noticed.map { $0.seat == seat && $0.at.duration(to: now) < .seconds(1) } ?? false
        let id = goesOn ? noticed!.id : (noticed?.id ?? 0) + 1
        noticed = (id, seat, now)
        notice = Notice(id: id, text: text)
        if goesOn, let last = events.indices.last { events[last].text = text } else {
            events = events.suffix(99) + [Event(id: id, text: text, after: party?.chat.last?.id)]
        }
        noticeEnd?.cancel()
        noticeEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.notice = nil }
        }
    }
}
