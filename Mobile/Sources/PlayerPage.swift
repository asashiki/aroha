import ArohaCore
import ArohaDanmaku
import ArohaDesign
import ArohaPages
import ArohaPlayer
import ArohaPluginSDK
import ArohaTogether
import AVFoundation
import MediaPlayer
import SwiftUI

/// The film keeps the whole screen. Playing sits in the middle, everything else in small pieces of glass along the edges,
/// and options come in from the right: over the lower corner where there is room, and on a phone beside the buttons, which
/// move over. While the film is in the small window the page stays, unseen, because it holds the layer that window shows.
struct PlayerPage: View {
    private var model: PlayerModel { .shared }
    private var isAway: Bool { model.isPictureInPicture }
    @State private var chrome = PlayerChrome()

    var body: some View {
        GeometryReader { space in
            let insets = space.safeAreaInsets
            let size = CGSize(width: space.size.width + insets.leading + insets.trailing, height: space.size.height + insets.top + insets.bottom)
            // A phone is still turning.
            let fits = size.width > size.height || Rotation.isFree
            let isRoomy = min(size.width, size.height) >= 480
            let place = PlayerPlaces(size: size, edge: max(isRoomy ? 24 : 16, insets.leading, insets.trailing), foot: isRoomy || insets.bottom > 0 ? 18 : 8, isSide: chrome.isSide)
            let isShown = fits && chrome.isShown && !chrome.isLocked
            layers(place, isShown: isShown)
                .frame(width: size.width, height: size.height)
                .ignoresSafeArea()
                .onChange(of: Lift(isShown: isShown && !isAway, height: size.height), initial: true) { _, lift in
                    model.setControlsOverlayVisible(lift.isShown, windowHeight: lift.height)
                }
                .onChange(of: Room(width: isShown && place.words < size.width && !isAway ? place.words : nil, size: size)) { _, room in
                    model.setSubtitleRoom(room.width, of: room.size)
                }
        }
        .ignoresSafeArea(.keyboard)
        .background(Theme.Panel.backdrop.ignoresSafeArea())
        .background(SystemVolume.Host().frame(width: 1, height: 1).opacity(0.01))
        .opacity(isAway ? 0 : 1).allowsHitTesting(!isAway).accessibilityHidden(isAway)
        .statusBarHidden(!isAway)
        .persistentSystemOverlays(isAway ? .automatic : .hidden)
        .defersSystemGestures(on: isAway ? [] : .all)
        .environment(\.colorScheme, .dark).environment(\.isOverFilm, true)
        .task(id: chrome.idleKey(isPlaying: model.phase == .playing && !model.isPaused)) {
            guard chrome.hidesByItself, model.phase == .playing, !model.isPaused else { return }
            // The walk through the pages finds a button too slowly for the four seconds.
            let stay = UserDefaults.standard.double(forKey: "player.controlsStay")
            try? await Task.sleep(for: .seconds(stay > 0 ? stay : 4))
            if !Task.isCancelled { withAnimation(Motion.chrome) { chrome.isShown = false } }
        }
        .task(id: isBuffering) {
            // Moving the subtitles of a paused film draws its frame anew, which mpv reports as a short seek.
            if isBuffering { try? await Task.sleep(for: .milliseconds(400)) }
            if !Task.isCancelled { chrome.isWaiting = isBuffering }
        }
        .onChange(of: model.phase) { _, phase in
            if phase == .ended { withAnimation(Motion.chrome) { chrome.isShown = true } }
        }
        .onChange(of: model.request?.item?.ref) {
            chrome.scrub = nil
            chrome.show(nil)
        }
        .onChange(of: DanmakuStore.shared.status) { _, status in
            switch status {
            case .loaded(let count, _): model.osdMessage = count > 0 ? "\(count) 条弹幕" : "这一集还没有弹幕"
            case .notMatched: model.osdMessage = "没匹配到弹幕，可以在「模块」的弹幕里搜索"
            case .failed: model.osdMessage = "弹幕没加载出来，可以在「模块」的弹幕里重试"
            case .idle, .loading, .off: break
            }
        }
        .onDisappear {
            model.setControlsOverlayVisible(false)
            model.setSubtitleRoom(nil, of: .zero)
        }
    }

    private var isBuffering: Bool { model.phase == .buffering || model.isBuffering }

    private struct Lift: Equatable { let isShown: Bool, height: Double }
    private struct Room: Equatable { let width: Double?, size: CGSize }

    private func layers(_ place: PlayerPlaces, isShown: Bool) -> some View {
        ZStack {
            PlayerVideoView()
            // Below the title while that is there.
            if !isAway {
                FilmDanmaku(chrome: chrome, drop: isShown ? 56 : 0)
                overlays(.belowControls)
            }
            PlayerGestures(chrome: chrome, size: place.size, edge: place.edge)
            Shades().opacity(isShown ? 1 : 0).allowsHitTesting(false)
            // In the part that the options leave.
            PlayerState(chrome: chrome).offset(y: isShown ? -place.lift : 0)
                .frame(width: isShown && place.isSqueezed ? place.words : place.size.width).frame(maxWidth: .infinity, alignment: .leading).zIndex(1)
            ScrubTime(chrome: chrome)
            if !isAway { overlays(.hud) }
            if isShown {
                PlayerControls(chrome: chrome, place: place).transition(.opacity)
            }
            if !isAway, !chrome.isLocked {
                TogetherFilm(chrome: chrome, isShown: isShown, edge: place.edge, width: isShown && place.isSqueezed ? place.words : place.size.width,
                             top: place.isNarrow ? 118 : 66)
            }
            if isShown { PlayerPanels(chrome: chrome, place: place) }
            if !chrome.isSide {
                EpisodePill().padding(.trailing, place.edge).padding(.bottom, isShown ? place.tools + 54 : 24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            if chrome.isLocked, chrome.offersUnlock {
                RoundButton(.unlock, "解锁") { withAnimation(Motion.chrome) { (chrome.isLocked, chrome.isShown, chrome.offersUnlock) = (false, true, false) } }
                    .padding(.leading, place.edge).frame(maxWidth: .infinity, alignment: .leading).transition(.opacity)
            }
            // Beside the options and below the title, which it would cover there.
            PlayerMessage(chrome: chrome).padding(.top, isShown && chrome.isSide ? 52 : 0)
                .frame(width: isShown ? place.words : place.size.width).frame(maxWidth: .infinity, alignment: .leading)
            if let lifted = chrome.lifted {
                Mark(lifted.module.mark, size: 24).foregroundStyle(Theme.Panel.text).frame(width: 52, height: 52)
                    .background(Theme.surfaceHigh.opacity(0.96), in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
                    .shadow(color: Theme.shadow.opacity(0.5), radius: 17, y: 14)
                    .position(x: lifted.at.x, y: lifted.at.y - 32).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    /// What installed modules draw over the film.
    private func overlays(_ layer: PlayerOverlay.Layer) -> some View {
        ForEach(PluginHost.shared.playerOverlays.filter { $0.layer == layer }) { overlay in
            overlay.content(model).allowsHitTesting(overlay.interactive)
        }
    }
}

/// Where things stand on the film.
private struct PlayerPlaces {
    static let side = 304.0
    let size: CGSize
    let edge: Double
    /// Below the timeline.
    let foot: Double
    let isSide: Bool

    /// The options lie above the buttons and the timeline, and nothing has to move over. Only a phone on its side is too low
    /// for that.
    private var isOver: Bool { isSide && (min(size.width, size.height) >= 480 || size.height > size.width) }
    var isSqueezed: Bool { isSide && !isOver }
    /// The upper row has no room for everything beside the title.
    var isNarrow: Bool { size.width < 560 }

    /// From the right edge to the options.
    var right: Double { max(12, edge - 16) }
    /// What the buttons have when they moved over, and without.
    var free: Double { size.width - edge - (isSqueezed ? right + Self.side + 16 : edge) }
    /// Below the buttons over the timeline.
    var tools: Double { foot + 34 }
    /// Left of the options.
    private var beside: Double { size.width - right - Self.side - 16 }
    /// The part of the screen, from its left, whose middle the subtitles take.
    var words: Double { isSqueezed ? 2 * edge + free : isOver && beside >= 260 ? beside : size.width }
    /// How far the buttons in the middle move up beside the options: in less width the subtitles take more lines, which
    /// would reach them on a phone.
    var lift: Double { isSqueezed && size.height < 500 ? 36 : 0 }

    /// Below the options.
    var lower: Double { isOver ? tools + 54 : 12 }
    /// How high the options may be. They leave the buttons in the middle free, and a film that is too narrow for the
    /// subtitles beside them.
    var most: Double {
        if !isOver { return size.height - 24 }
        if size.width / 2 + 130 < beside { return size.height - lower - 68 }
        if beside >= 260 { return size.height / 2 - 48 - lower }
        return max(200, (size.height - size.width * 9 / 16) / 2 - lower - 12)
    }

    /// The same above a keyboard. Where that leaves too little to read, the options cover the buttons in the middle.
    func most(above keyboard: Double) -> Double {
        guard keyboard > 0 else { return most }
        let all = min(most, size.height - keyboard - 20)
        guard isOver, size.width / 2 + 130 >= beside else { return all }
        let below = size.height / 2 - 48 - max(lower, keyboard + 8)
        return below >= 150 ? min(all, below) : all
    }
}

@MainActor @Observable
final class PlayerChrome {
    enum Panel: Hashable { case speed, dial, more, tracks, modules, module(PhoneModules.Module), danmakuSearch, chat }
    struct Lifted { let module: PhoneModules.Module, isFromBar: Bool, start: CGPoint; var at: CGPoint, isOverBar = false }

    var isShown = true
    var isLocked = false
    var offersUnlock = false
    /// The film has been waiting for its data long enough to say so.
    var isWaiting = false
    private(set) var panel: Panel?
    /// Where the finger is looking for a place, in seconds.
    var scrub: Double?
    var isFast = false
    var level: (symbol: String, value: Double, isLeading: Bool)?
    /// Counts what the viewer does, so that the controls stay a while after it.
    private(set) var touches = 0
    /// A module on its way to the control bar, or off it.
    var lifted: Lifted?
    @ObservationIgnored private var toggled = Date.distantPast

    /// The options, which take the right side. The speeds only take the place of some buttons.
    var isSide: Bool { panel != nil && !isSpeed }
    var isSpeed: Bool { panel == .speed || panel == .dial }

    func touched() { touches += 1 }

    /// Not while the microphone waits to be told whether it may hear the film.
    var hidesByItself: Bool { isShown && panel == nil && scrub == nil && !isLocked && TogetherRoom.shared.voice?.asksAboutOutput == nil }
    func idleKey(isPlaying: Bool) -> Int { hidesByItself && isPlaying ? touches : -1 }

    func show(_ wanted: Panel?) {
        withAnimation(Motion.sidebar) { panel = wanted }
        touched()
    }
    func toggle(_ wanted: Panel) { show(panel == wanted ? nil : wanted) }

    /// The button stands where a double tap lands, which has to count once.
    func togglePause() {
        touched()
        guard Date().timeIntervalSince(toggled) > 0.3 else { return }
        toggled = Date()
        PlayerModel.shared.togglePause()
    }

    /// One with options shows them, any other is simply switched.
    func open(_ module: PhoneModules.Module) {
        if module.hasOptions { show(.module(module)) } else { Shell.shared.set(module, on: !PhoneModules.shared.isOn(module)) }
    }
}

private struct Shades: View {
    var body: some View {
        ZStack {
            Theme.Panel.shade.opacity(0.14)
            LinearGradient(colors: [Theme.Panel.shade.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 110).frame(maxHeight: .infinity, alignment: .top)
            LinearGradient(colors: [.clear, Theme.Panel.shade.opacity(0.66)], startPoint: .top, endPoint: .bottom)
                .frame(height: 170).frame(maxHeight: .infinity, alignment: .bottom)
        }
    }
}

// MARK: - Controls

private struct PlayerControls: View {
    let chrome: PlayerChrome
    let place: PlayerPlaces
    private var model: PlayerModel { .shared }
    private var launcher: PlaybackLauncher { .shared }
    private var modules: PhoneModules { .shared }

    var body: some View {
        let isScrubbing = chrome.scrub != nil
        ZStack {
            VStack(spacing: 0) {
                title.frame(height: 44).padding(.top, 12)
                if place.isNarrow, !place.isSqueezed {
                    TogetherCaps(chrome: chrome).frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 8)
                }
                Spacer(minLength: 0)
                row.frame(height: 44).padding(.bottom, place.tools)
            }
            .opacity(isScrubbing ? 0 : 1)
            middle.offset(y: -place.lift).opacity(isScrubbing ? 0 : 1)
            HStack(spacing: 12) {
                time(chrome.scrub ?? model.position)
                Timeline(chrome: chrome)
                time(model.duration)
            }
            .frame(height: 32).padding(.bottom, place.foot).frame(maxHeight: .infinity, alignment: .bottom)
        }
        .animation(Motion.appear, value: isScrubbing)
        .frame(width: place.free).padding(.leading, place.edge)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Motion.sidebar, value: chrome.isSide)
    }

    private var title: some View {
        HStack(spacing: 12) {
            RoundButton(.back, "返回") { model.stop() }
            VStack(alignment: .leading, spacing: 1) {
                Text(model.request?.title ?? "").font(.system(size: 16, weight: .semibold)).lineLimit(1)
                let item = model.request?.item
                let episode = item?.kind == .episode && item?.seriesTitle != nil ? item?.index.map { "第 \($0) 集　\(item?.title ?? "")" } : nil
                if let line = episode ?? model.request?.subtitle { Text(line).font(.system(size: 12)).foregroundStyle(Theme.Panel.text.opacity(0.78)).lineLimit(1) }
            }
            .foregroundStyle(Theme.Panel.text).shadow(color: Theme.Panel.shade.opacity(0.45), radius: 2)
            .frame(maxWidth: .infinity, alignment: .leading).allowsHitTesting(false)
            if place.isSqueezed { TogetherCaps(chrome: chrome, isShort: true) } else {
                if !place.isNarrow { TogetherCaps(chrome: chrome) }
                HStack(spacing: 0) {
                    if model.canPictureInPicture { button("小窗", .window) { model.togglePictureInPicture() } }
                    button("锁定", .lock) {
                        chrome.show(nil)
                        withAnimation(Motion.chrome) { chrome.isLocked = true }
                        model.osdMessage = "已锁定"
                    }
                }
                .caps()
            }
        }
        .besideWindowButtons()
    }

    private var middle: some View {
        HStack(spacing: 34) {
            if launcher.queue.count > 1 { step(.previous, "上一集", launcher.hasPrevious) { try await launcher.previous() } }
            let isLoading = model.phase == .loading || chrome.isWaiting, isFailed = if case .failed = model.phase { true } else { false }
            Button { chrome.togglePause() } label: {
                Glyph(model.showsPlay ? .play : .pause, size: 38).foregroundStyle(Theme.Panel.text).frame(width: 72, height: 72).glass(Circle()).contentShape(Circle())
            }
            .buttonStyle(PressStyle(scale: 0.94)).accessibilityLabel(model.showsPlay ? "播放" : "暂停")
            // The wheel or the message stands here then.
            .opacity(isLoading || isFailed ? 0 : 1).allowsHitTesting(!isFailed)
            if launcher.queue.count > 1 { step(.next, "下一集", launcher.hasNext) { try await launcher.next() } }
        }
    }

    private func step(_ glyph: Glyph.Kind, _ label: String, _ isThere: Bool, go: @escaping () async throws -> Void) -> some View {
        Button {
            chrome.touched()
            Task { do { try await go() } catch { model.osdMessage = "无法播放：\(error.localizedDescription)" } }
        } label: {
            Glyph(glyph, size: 26).foregroundStyle(Theme.Panel.text).frame(width: 52, height: 52).glass(Circle()).contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.94)).accessibilityLabel(label).disabled(!isThere).opacity(isThere ? 1 : 0.35)
    }

    private var row: some View {
        HStack(spacing: 0) {
            let lifted = chrome.lifted, mayLand = lifted.map { !$0.isFromBar && canLand($0.module) } ?? false
            if !modules.inPlayer.isEmpty || mayLand {
                HStack(spacing: 0) {
                    ForEach(modules.inPlayer, id: \.self) { pin($0).opacity(lifted?.module == $0 ? 0.3 : 1) }
                    if mayLand {
                        RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                            .strokeBorder(Theme.Panel.ink.opacity(lifted?.isOverBar == true ? 1 : 0.6), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            .background(Theme.Panel.ink.opacity(lifted?.isOverBar == true ? 0.28 : 0), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                            .frame(width: 34, height: 34).padding(.horizontal, 4)
                    }
                }
                .caps()
            }
            Spacer(minLength: 0)
            if !place.isSqueezed {
                HStack(spacing: 0) {
                    button("截图", .camera) { Task { await Album.keepScreenshot() } }
                    SpeedButton(chrome: chrome)
                    button("模块", .modules) { chrome.toggle(.modules) }
                    button("更多", .more) { chrome.toggle(.more) }
                }
                .caps()
                // The speeds lie over them. The button stays, since the finger that turns the dial is still on it.
                .opacity(chrome.isSpeed ? 0.011 : 1).accessibilityHidden(chrome.isSpeed)
            }
        }
    }

    private func canLand(_ module: PhoneModules.Module) -> Bool { !modules.inPlayer.contains(module) && modules.inPlayer.count < modules.window.playerRoom }

    /// A tap switches the module, or shows the options of one that has to be told to begin. Held, any shows its options,
    /// and dragged off the bar it leaves.
    private func pin(_ module: PhoneModules.Module) -> some View {
        let isOn = modules.isOn(module)
        func act() {
            if modules.isTool(module) {
                if !isOn { Shell.shared.set(module, on: true) }
                chrome.toggle(.module(module))
            } else {
                Shell.shared.set(module, on: !isOn)
                model.osdMessage = "\(module.title)\(isOn ? "关了" : "开了")"
                chrome.touched()
            }
        }
        return Mark(module.mark, size: 22).foregroundStyle(Theme.Panel.text.opacity(isOn ? 1 : 0.45)).frame(width: 42, height: 44)
            .overlay { TouchArea(tap: { _ in act() }, hold: { chrome.carry(module, isFromBar: true, $0, $1, place) }) }
            .accessibilityElement().accessibilityLabel(module.title).accessibilityValue(isOn ? "开" : "关").accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, act)
            .accessibilityAction(named: "选项") { chrome.open(module) }
    }

    private func time(_ seconds: Double) -> some View {
        Text(Format.clock(seconds)).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.Panel.text)
            .shadow(color: Theme.Panel.shade.opacity(0.5), radius: 2).fixedSize()
    }

    private func button(_ label: String, _ glyph: Glyph.Kind, action: @escaping () -> Void) -> some View {
        Button {
            action()
            chrome.touched()
        } label: { Glyph(glyph, size: 22).foregroundStyle(Theme.Panel.text).frame(width: 42, height: 44).contentShape(Rectangle()) }
            .buttonStyle(PressStyle(scale: 0.88)).accessibilityLabel(label)
    }
}

extension PlayerChrome {
    /// Let go where it was, a module shows its options.
    fileprivate func carry(_ module: PhoneModules.Module, isFromBar: Bool, _ phase: TouchArea.Phase, _ at: CGPoint, _ place: PlayerPlaces) {
        touched()
        let modules = PhoneModules.shared
        switch phase {
        case .began:
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            lifted = Lifted(module: module, isFromBar: isFromBar, start: at, at: at)
        case .moved:
            lifted?.at = at
            lifted?.isOverBar = at.y > place.size.height - place.tools - 60 && at.x < place.edge + place.free
        case .ended, .cancelled:
            guard let now = lifted else { return }
            let hasMoved = hypot(now.at.x - now.start.x, now.at.y - now.start.y) > 8
            withAnimation(Motion.appear) {
                lifted = nil
                guard phase == .ended, hasMoved else { return }
                if isFromBar, !now.isOverBar { modules.takeOutOfPlayer(module) } else if !isFromBar, now.isOverBar { modules.putInPlayer(module) }
            }
            if phase == .ended, !hasMoved { open(module) }
        }
    }
}

extension View {
    /// A few buttons in one piece of glass.
    func caps() -> some View { padding(.horizontal, 5).frame(height: 44).glass(Capsule()) }
}

private let speeds = [0.75, 1, 1.25, 1.5, 2]

private func rate(_ speed: Double) -> String { speed.formatted(.number.precision(.fractionLength(0...2))) }

/// A tap shows a few speeds. Held, it becomes a dial that follows the finger, and that closes when it lets go.
private struct SpeedButton: View {
    let chrome: PlayerChrome
    private var model: PlayerModel { .shared }
    @State private var start: (x: Double, speed: Double)?

    var body: some View {
        // Not a group, whose parts would each have a touch area of their own.
        ZStack {
            if abs(model.speed - 1) < 0.01 { Glyph(.speed, size: 22) } else {
                Text(verbatim: rate(model.speed) + "×").font(.system(size: 14, weight: .bold)).monospacedDigit().fixedSize()
            }
        }
        .foregroundStyle(Theme.Panel.text).frame(width: 42, height: 44)
        .overlay { TouchArea(delay: 0.3, tap: { _ in chrome.toggle(.speed) }, hold: slid) }
        .accessibilityElement().accessibilityLabel("倍速").accessibilityValue(rate(model.speed)).accessibilityAddTraits(.isButton)
        .accessibilityAction { chrome.toggle(.speed) }
    }

    private func slid(_ phase: TouchArea.Phase, _ at: CGPoint) {
        switch phase {
        case .began:
            start = (Double(at.x), model.speed)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            chrome.show(.dial)
        case .moved:
            guard let start else { return }
            let range = SpeedDial.range, moved = (Double(at.x) - start.x) / SpeedDial.width
            let wanted = start.speed + moved * (range.upperBound - range.lowerBound)
            let speed = (min(max(wanted, range.lowerBound), range.upperBound) * 20).rounded() / 20
            if speed != model.speed { model.setSpeed(speed) }
        case .ended, .cancelled:
            start = nil
            chrome.show(nil)
        }
    }
}

private struct Timeline: View {
    let chrome: PlayerChrome
    private var model: PlayerModel { .shared }
    @GestureState private var isDown = false
    @State private var isDragged = false

    var body: some View {
        GeometryReader { space in
            let width = space.size.width, length = max(model.duration, 0.1), height = chrome.scrub == nil ? 4.0 : 8
            let at = min(max((chrome.scrub ?? model.position) / length, 0), 1), ready = min((model.position + model.buffered) / length, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.Panel.ink.opacity(0.24)).frame(height: height)
                Capsule().fill(Theme.Panel.ink.opacity(0.22)).frame(width: width * ready, height: height)
                Capsule().fill(Theme.Panel.text).frame(width: width * at, height: height)
                Circle().fill(Theme.Panel.text).frame(width: 14, height: 14)
                    .scaleEffect(chrome.scrub == nil ? 1 : 1.35).shadow(color: Theme.Panel.shade.opacity(0.4), radius: 3, y: 1)
                    .offset(x: width * at - 7)
            }
            .animation(Motion.tooltip, value: chrome.scrub == nil)
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).updating($isDown) { _, isDown, _ in isDown = true }.onChanged { drag in
                guard model.duration > 0 else { return }
                if chrome.panel != nil { chrome.show(nil) }
                isDragged = true
                chrome.scrub = min(max(drag.location.x / width, 0), 1) * model.duration
            }.onEnded { _ in
                isDragged = false
                chrome.finishScrub()
            })
            .onChange(of: isDown) {
                // The system took the touch away, and the gesture doesn't end.
                guard !isDown, isDragged else { return }
                isDragged = false
                chrome.scrub = nil
            }
        }
        .accessibilityElement().accessibilityLabel("进度").accessibilityValue(Format.clock(model.position))
        .accessibilityAdjustableAction { model.seek(by: $0 == .increment ? 10 : -10) }
    }
}

extension PlayerChrome {
    func finishScrub() {
        guard let target = scrub else { return }
        PlayerModel.shared.seek(to: target)
        touched()
        // Until the player reports the new place, the knob would jump back to the old one.
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            if scrub == target { scrub = nil }
        }
    }
}

// MARK: - Options

private struct PlayerPanels: View {
    let chrome: PlayerChrome
    let place: PlayerPlaces
    @State private var keyboard = 0.0
    /// The options with a field to write in, which stays above the keyboard.
    private var lift: Double { chrome.panel == .chat || chrome.panel == .module(.together) ? keyboard : 0 }

    var body: some View {
        ZStack {
            if chrome.isSpeed {
                ZStack { if chrome.panel == .dial { SpeedDial() } else { SpeedRow(chrome: chrome).frame(width: 290) } }
                    .padding(.trailing, place.edge).padding(.bottom, place.tools - 5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .transition(.opacity.combined(with: .offset(y: 8)))
            }
            if chrome.isSide, let panel = chrome.panel {
                SidePanel(chrome: chrome, panel: panel, place: place, most: place.most(above: lift))
                    .padding(.trailing, place.right).padding(.top, 12).padding(.bottom, max(place.lower, lift > 0 ? lift + 8 : 0))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .transition(.opacity.combined(with: .offset(x: 28)))
            }
        }
        .modifier(KeyboardHeight(height: $keyboard))
    }
}

/// Any speed, while the finger that held the button slides.
private struct SpeedDial: View {
    static let width = 240.0, range = 0.5...3.0
    private var model: PlayerModel { .shared }

    var body: some View {
        let range = Self.range, part = (min(max(model.speed, range.lowerBound), range.upperBound) - range.lowerBound) / (range.upperBound - range.lowerBound)
        HStack(spacing: 14) {
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.Panel.ink.opacity(0.22))
                Capsule().fill(Theme.Panel.text).frame(width: max(8, Self.width * part))
            }
            .frame(width: Self.width, height: 8)
            Text(verbatim: rate(model.speed) + "×").font(.system(size: 17, weight: .bold)).monospacedDigit().foregroundStyle(Theme.Panel.text)
                .frame(width: 56, alignment: .trailing)
        }
        .padding(.horizontal, 18).frame(height: 54).glass(Capsule(), cover: 0.5)
        .allowsHitTesting(false).accessibilityHidden(true)
        .sensoryFeedback(.selection, trigger: Int((model.speed * 4).rounded(.down)))
    }
}

private struct SpeedRow: View {
    let chrome: PlayerChrome
    private var model: PlayerModel { .shared }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(speeds, id: \.self) { speed in
                let isOn = abs(speed - model.speed) < 0.01
                Button {
                    model.setSpeed(speed)
                    Task {
                        try? await Task.sleep(for: .milliseconds(260))
                        if chrome.panel == .speed { chrome.show(nil) }
                    }
                } label: {
                    Text(verbatim: rate(speed)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(isOn ? Theme.Panel.onText : Theme.Panel.text.opacity(0.76))
                        .frame(maxWidth: .infinity).frame(height: 42)
                        .background(Theme.Panel.text.opacity(isOn ? 1 : 0), in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("\(rate(speed)) 倍").accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(6).glass(RoundedRectangle(cornerRadius: 22, style: .continuous), cover: 0.5)
        .sensoryFeedback(.selection, trigger: model.speed)
    }
}

private struct SidePanel: View {
    let chrome: PlayerChrome
    let panel: PlayerChrome.Panel
    let place: PlayerPlaces
    let most: Double
    private var model: PlayerModel { .shared }
    private var modules: PhoneModules { .shared }
    @State private var height = 200.0
    @AppStorage(SettingKey.autoPlayNext.rawValue) private var playsNext = true
    @AppStorage(SettingKey.autoSkipIntro.rawValue) private var skipsIntro = false
    @AppStorage(SettingKey.autoSkipCredits.rawValue) private var skipsCredits = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if let back { head(.back, back.label) { chrome.show(back.panel) }.padding(.leading, -14) }
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.Panel.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                head(.close, "关闭") { chrome.show(nil) }
            }
            .padding(.leading, 16).padding(.trailing, 4).padding(.top, 4).frame(height: 46)
            if panel == .chat {
                TogetherTalk().frame(height: max(0, min(most, 420) - 46))
            } else { ScrollView {
                VStack(alignment: .leading, spacing: 10) { content }
                    .padding(.horizontal, 12).padding(.top, 2).padding(.bottom, 14)
                    .onGeometryChange(for: Double.self) { $0.size.height } action: { height = $0 }
            }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
            .scrollDisabled(chrome.lifted != nil).scrollDismissesKeyboard(.immediately)
            // As high as its content, up to what there is room for. The keyboard covers the lower part of the search.
            .frame(height: max(0, panel == .danmakuSearch ? most - 46 : min(height, most - 46)))
            .id(panel) }
        }
        .frame(width: PlayerPlaces.side)
        .clipShape(shape).contentShape(shape)
        .glass(shape, cover: 0.62)
        .environment(\.hasLowRows, true)
    }

    private func head(_ glyph: Glyph.Kind, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Glyph(glyph, size: 20).foregroundStyle(Theme.Panel.text.opacity(0.76)).frame(width: 42, height: 42).contentShape(Rectangle()) }
            .buttonStyle(PressStyle(scale: 0.88)).accessibilityLabel(label)
    }

    /// Where the arrow beside the title leads.
    private var back: (label: String, panel: PlayerChrome.Panel)? {
        switch panel {
        case .module: ("返回模块", .modules)
        case .danmakuSearch: ("返回弹幕", .module(.danmaku))
        case .tracks: ("返回更多", .more)
        case .modules, .more, .speed, .dial, .chat: nil
        }
    }

    private var title: String {
        switch panel {
        case .tracks: "字幕和音轨"
        case .modules: "模块"
        case .module(let module): module.title
        case .danmakuSearch: "搜索弹幕"
        case .chat: "聊天"
        case .more, .speed, .dial: "更多"
        }
    }

    @ViewBuilder private var content: some View {
        switch panel {
        case .tracks: tracks
        case .modules: list
        case .module(let module): ModuleOptions(module: module) { chrome.show(.danmakuSearch) }
        case .danmakuSearch: DanmakuSearch { chrome.show(.module(.danmaku)) }
        case .chat: EmptyView()
        case .more, .speed, .dial: more
        }
    }

    @ViewBuilder private var tracks: some View {
        let subtitles = model.tracks.filter { $0.kind == .subtitle }, sounds = model.tracks.filter { $0.kind == .audio }
        OptionBox {
            OptionButton(title: subtitles.isEmpty ? "没有字幕" : "关闭字幕", isChosen: model.selectedSubtitle == nil) { model.selectTrack(.subtitle, id: nil) }
                .disabled(subtitles.isEmpty)
            ForEach(subtitles) { track in
                OptionLine()
                OptionButton(title: track.displayTitle, isChosen: track.isSelected) { model.selectTrack(.subtitle, id: track.id) }
            }
        }
        // One sound track leaves nothing to choose.
        if sounds.count > 1 {
            Text("音轨").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.tertiaryText).padding(.horizontal, 4)
            OptionBox {
                ForEach(sounds) { track in
                    if track.id != sounds.first?.id { OptionLine() }
                    OptionButton(title: track.displayTitle, isChosen: track.isSelected) { model.selectTrack(.audio, id: track.id) }
                }
            }
        }
    }

    @ViewBuilder private var list: some View {
        OptionBox {
            let all = modules.all.filter(modules.worksInPlayer)
            ForEach(all, id: \.self) { module in
                if module != all.first { OptionLine() }
                let isOn = modules.isOn(module)
                HStack(spacing: 10) {
                    HStack(spacing: 11) {
                        Mark(module.mark, size: 18).opacity(isOn ? 1 : 0.5)
                        Text(module.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                        if module.hasOptions { Chevron() }
                    }
                    .foregroundStyle(Theme.Panel.text).frame(maxHeight: .infinity)
                    .overlay { TouchArea(tap: { _ in chrome.open(module) }, hold: { chrome.carry(module, isFromBar: false, $0, $1, place) }) }
                    .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { chrome.open(module) }
                    .accessibilityAction(named: "放到画面左下角") { modules.putInPlayer(module) }
                    Toggle(module.title, isOn: Binding(get: { isOn }, set: { Shell.shared.set(module, on: $0) })).toggleStyle(SwitchStyle(isBare: true))
                }
                .padding(.horizontal, 12).frame(height: 46)
            }
        }
        let room = modules.window.playerRoom
        Text(modules.inPlayer.count >= room ? "画面左下角最多放 \(room) 个，按住能拖走" : "常用的按住，拖到画面左下角")
            .font(.system(size: 12)).foregroundStyle(Theme.Panel.text.opacity(0.6)).padding(.horizontal, 4)
    }

    @ViewBuilder private var more: some View {
        OptionBox {
            let subtitle = model.tracks.first { $0.kind == .subtitle && $0.isSelected }
            OptionButton(title: "字幕和音轨", note: subtitle?.displayTitle ?? "没有显示字幕", leads: true) { chrome.show(.tracks) }
            OptionLine()
            let scale = model.subtitleStyle.scale
            OptionSlider(title: "字幕大小", text: "\(Int((scale * 100).rounded()))%", value: Binding(get: { scale }, set: {
                var style = model.subtitleStyle
                style.scale = $0
                model.setSubtitleStyle(style)
            }), range: 0.5...2, step: 0.05)
        }
        OptionBox {
            OptionPick(title: "画面", choices: [(VideoZoomMode.fit, "适应"), (.fill, "铺满"), (.aspect16x9, "16:9"), (.aspect4x3, "4:3")],
                       chosen: Binding(get: { model.videoZoomMode }, set: { model.setVideoZoomMode($0) }))
        }
        OptionBox {
            OptionToggle(title: "自动跳过片头", isOn: $skipsIntro)
            OptionLine()
            OptionToggle(title: "自动跳过片尾", isOn: $skipsCredits)
            OptionLine()
            OptionToggle(title: "自动播放下一集", isOn: $playsNext)
        }
    }
}

// MARK: - Over the film

private struct FilmDanmaku: View {
    let chrome: PlayerChrome
    let drop: Double

    var body: some View {
        DanmakuLayer()
            .offset(y: drop).opacity(chrome.scrub == nil ? 1 : 0).animation(Motion.chrome, value: chrome.scrub == nil)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct PlayerState: View {
    let chrome: PlayerChrome
    private var model: PlayerModel { .shared }

    var body: some View {
        if case .failed(let message) = model.phase {
            let shape = RoundedRectangle(cornerRadius: Radius.large, style: .continuous)
            VStack(spacing: 12) {
                Text("无法播放").font(.system(size: 16, weight: .semibold))
                Text(message).font(.system(size: 13)).foregroundStyle(Theme.Panel.text.opacity(0.76)).multilineTextAlignment(.center).lineLimit(4)
                HStack(spacing: 10) {
                    Button("重试") { model.retry() }.buttonStyle(.borderedProminent).tint(Theme.Panel.text).foregroundStyle(Theme.Panel.onText)
                    Button("关闭") { model.stop() }.buttonStyle(.bordered).tint(Theme.Panel.text)
                }
            }
            .foregroundStyle(Theme.Panel.text).padding(20).frame(maxWidth: 340).glass(shape, cover: 0.8).zIndex(1)
        } else if model.phase == .loading || chrome.isWaiting {
            ProgressView().controlSize(.large).tint(Theme.Panel.ink).allowsHitTesting(false)
        }
    }
}

private struct ScrubTime: View {
    let chrome: PlayerChrome

    var body: some View {
        if let place = chrome.scrub {
            Text(Format.clock(place)).font(.system(size: 44, weight: .bold)).monospacedDigit().foregroundStyle(Theme.Panel.ink)
                .shadow(color: Theme.Panel.shade.opacity(0.7), radius: 10, y: 2).allowsHitTesting(false).transition(.opacity)
        }
    }
}

/// Skips the opening, or goes to the next episode.
private struct EpisodePill: View {
    private var model: PlayerModel { .shared }

    var body: some View {
        if let action = model.episodeAction {
            HStack(spacing: 0) {
                Button { model.performEpisodeAction() } label: {
                    Text(title(action)).font(.system(size: 14, weight: .semibold)).padding(.leading, 18).padding(.trailing, 8).frame(height: 44)
                }
                Button { model.cancelEpisodeAction() } label: { Glyph(.close, size: 16).frame(width: 40, height: 44) }
                    .accessibilityLabel("取消")
            }
            .buttonStyle(.plain).foregroundStyle(Theme.Panel.text)
            .background(alignment: .leading) {
                GeometryReader { Theme.Panel.ink.opacity(0.16).frame(width: $0.size.width * model.episodeActionProgress) }
            }
            .clipShape(Capsule()).glass(Capsule(), cover: 0.3).transition(.opacity)
        }
    }

    private func title(_ action: EpisodeAction) -> String {
        switch action {
        case .skip(let marker): marker.kind == .intro ? "跳过片头" : "跳过片尾"
        case .next: "播放下一集"
        }
    }
}

/// What the player says, and the doubled speed.
private struct PlayerMessage: View {
    let chrome: PlayerChrome
    private var model: PlayerModel { .shared }

    var body: some View {
        VStack {
            if chrome.isFast {
                Label("2 倍速", systemImage: "forward.fill").pill()
            } else if let message = model.osdMessage {
                Text(message).pill().id(message)
            }
            Spacer()
        }
        .padding(.top, 14)
        .allowsHitTesting(false)
        .animation(Motion.message, value: chrome.isFast)
        .animation(Motion.message, value: model.osdMessage)
        .task(id: model.osdMessage) {
            guard model.osdMessage != nil else { return }
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { model.osdMessage = nil }
        }
    }
}

extension View {
    func pill() -> some View {
        font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.Panel.text).lineLimit(1)
            .padding(.horizontal, 15).frame(height: 36).glass(Capsule(), cover: 0.3).transition(.opacity.combined(with: .offset(y: -8)))
    }
}

/// Touches on the picture itself.
private struct PlayerGestures: View {
    let chrome: PlayerChrome
    let size: CGSize
    let edge: Double

    private enum Kind { case scrub, light, sound, fast, none }
    private var model: PlayerModel { .shared }
    @State private var kind: Kind?
    @State private var began: (position: Double, level: Double, speed: Double, isShown: Bool) = (0, 0, 1, true)
    @State private var holding: Task<Void, Never>?
    @State private var tapping: Task<Void, Never>?
    @State private var lastTap = Date.distantPast
    @State private var hop: (isForward: Bool, count: Int)?
    /// What a double tap in the middle did.
    @State private var pulse: (glyph: Glyph.Kind, count: Int)?
    @GestureState private var isDown = false

    var body: some View {
        Color.clear.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).updating($isDown) { _, isDown, _ in isDown = true }.onChanged(moved).onEnded(ended))
            .onChange(of: isDown) { if !isDown { abandon() } }
            .overlay { hopMark }
            .overlay { pulseMark }
            .overlay(alignment: chrome.level?.isLeading == false ? .trailing : .leading) { levelMark }
            .accessibilityElement().accessibilityLabel("画面").accessibilityAddTraits(.isButton)
            .accessibilityAction { if chrome.isLocked { offerUnlock() } else { withAnimation(Motion.chrome) { chrome.isShown.toggle() } } }
            .onDisappear { release() }
    }

    private func moved(_ drag: DragGesture.Value) {
        guard !chrome.isLocked else { return }
        if holding == nil, kind == nil {
            began = (model.position, 0, model.speed, chrome.isShown)
            holding = Task {
                try? await Task.sleep(for: .milliseconds(420))
                guard !Task.isCancelled, kind == nil, !model.isPaused else { return }
                kind = .fast
                chrome.isFast = true
                model.setSpeed(2)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
        let x = drag.translation.width, y = drag.translation.height
        if kind == nil, hypot(x, y) > 10 {
            holding?.cancel()
            if abs(x) > abs(y) {
                kind = model.duration > 0 ? .scrub : Kind.none
                chrome.show(nil)
                withAnimation(Motion.chrome) { chrome.isShown = true }
            } else if drag.startLocation.y > 24 {
                kind = drag.startLocation.x < size.width / 2 ? .light : .sound
                began.level = kind == .light ? UIScreen.main.brightness : SystemVolume.shared.value
            } else {
                kind = Kind.none
            }
        }
        switch kind {
        case .scrub: chrome.scrub = min(max(began.position + x / size.width * 420, 0), model.duration)
        case .light, .sound:
            let value = min(max(began.level - y / (size.height * 0.7), 0), 1)
            if kind == .light { UIScreen.main.brightness = value } else { SystemVolume.shared.value = value }
            chrome.level = (kind == .light ? "sun.max.fill" : "speaker.wave.2.fill", value, kind == .light)
        default: break
        }
    }

    private func ended(_ drag: DragGesture.Value) {
        if chrome.isLocked { return offerUnlock() }
        let done = kind
        release()
        switch done {
        case .scrub:
            chrome.finishScrub()
            withAnimation(Motion.chrome) { chrome.isShown = began.isShown }
        case nil: tapped(drag.location)
        default: break
        }
        chrome.touched()
    }

    private func release() {
        holding?.cancel()
        holding = nil
        if kind == .fast {
            model.setSpeed(began.speed)
            chrome.isFast = false
        }
        kind = nil
        withAnimation(Motion.appear) { chrome.level = nil }
    }

    /// The system took the touch away, and the gesture doesn't end.
    private func abandon() {
        guard holding != nil || kind != nil else { return }
        if kind == .scrub {
            chrome.scrub = nil
            withAnimation(Motion.chrome) { chrome.isShown = began.isShown }
        }
        release()
    }

    private func tapped(_ place: CGPoint) {
        let side = place.x < size.width * 0.36 ? -1.0 : place.x > size.width * 0.64 ? 1.0 : 0
        let isDouble = Date().timeIntervalSince(lastTap) < 0.3
        if isDouble, side == 0 {
            tapping?.cancel()
            lastTap = .distantPast
            let count = (pulse?.count ?? 0) + 1
            withAnimation(Motion.popUp) { pulse = (model.showsPlay ? .play : .pause, count) }
            chrome.togglePause()
            Task {
                try? await Task.sleep(for: .milliseconds(380))
                if pulse?.count == count { withAnimation(Motion.appear) { pulse = nil } }
            }
            return
        }
        if isDouble {
            tapping?.cancel()
            model.seek(by: side * model.seekShortSeconds)
            let count = (hop?.count ?? 0) + 1
            hop = (side > 0, count)
            lastTap = Date()
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                if hop?.count == count { withAnimation(Motion.appear) { hop = nil } }
            }
            return
        }
        lastTap = Date()
        tapping?.cancel()
        tapping = Task {
            // It may become a double tap.
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled else { return }
            if chrome.panel != nil { chrome.show(nil) } else { withAnimation(Motion.chrome) { chrome.isShown.toggle() } }
        }
    }

    private func offerUnlock() {
        withAnimation(Motion.chrome) { chrome.offersUnlock = true }
        tapping?.cancel()
        // VoiceOver takes its time to find the button.
        guard !UIAccessibility.isVoiceOverRunning else { return }
        tapping = Task {
            try? await Task.sleep(for: .seconds(2.2))
            if !Task.isCancelled { withAnimation(Motion.chrome) { chrome.offersUnlock = false } }
        }
    }

    @ViewBuilder private var pulseMark: some View {
        // With the controls there, the button itself changes.
        if let pulse, !chrome.isShown {
            Glyph(pulse.glyph, size: 34).foregroundStyle(Theme.Panel.text).frame(width: 76, height: 76)
                .background(Theme.Panel.shade.opacity(0.46), in: Circle()).allowsHitTesting(false).transition(.opacity.combined(with: .scale(scale: 0.8)))
        }
    }

    @ViewBuilder private var hopMark: some View {
        if let hop {
            let side = hop.isForward ? UnitPoint.trailing : .leading
            RadialGradient(colors: [Theme.Panel.ink.opacity(0.24), .clear], center: side, startRadius: 0, endRadius: size.height * 0.7)
                .overlay { Image(systemName: hop.isForward ? "goforward" : "gobackward").font(.system(size: 32, weight: .medium)).foregroundStyle(Theme.Panel.ink) }
                .frame(width: size.width * 0.36)
                .frame(maxWidth: .infinity, alignment: hop.isForward ? .trailing : .leading)
                .allowsHitTesting(false).transition(.opacity)
        }
    }

    @ViewBuilder private var levelMark: some View {
        if let level = chrome.level {
            Color.clear.frame(width: 44, height: 150)
                .overlay(alignment: .bottom) { Theme.Panel.text.frame(height: 150 * level.value) }
                .overlay(alignment: .bottom) {
                    Image(systemName: level.symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(level.value > 0.2 ? Theme.Panel.onText : Theme.Panel.text)
                        .padding(.bottom, 13)
                }
                .clipShape(Capsule()).glass(Capsule())
                .padding(.horizontal, edge + 6).allowsHitTesting(false).transition(.opacity)
        }
    }
}

/// The volume of the phone. The system lets an app change it only through its own slider.
@MainActor
final class SystemVolume {
    static let shared = SystemVolume()
    private let view = MPVolumeView(frame: .zero)
    private var slider: UISlider? { view.subviews.lazy.compactMap { $0 as? UISlider }.first }

    var value: Double {
        get { Double(AVAudioSession.sharedInstance().outputVolume) }
        set { slider?.value = Float(newValue) }
    }

    /// While it is on screen, the system shows no volume of its own.
    struct Host: UIViewRepresentable {
        func makeUIView(context: Context) -> UIView { SystemVolume.shared.view }
        func updateUIView(_ view: UIView, context: Context) {}
    }
}
