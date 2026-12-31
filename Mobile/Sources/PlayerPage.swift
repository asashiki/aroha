import ArohaCore
import ArohaDanmaku
import ArohaDesign
import ArohaPages
import ArohaPlayer
import AVFoundation
import MediaPlayer
import SwiftUI

/// The film keeps the whole screen, the controls lie over it like on the Mac, and the subtitles make room for them. Held
/// upright, the film is at the top and the controls are below it. While the film is in the small window the page stays,
/// unseen, because it holds the layer that window shows.
struct PlayerPage: View {
    private var model: PlayerModel { .shared }
    private var isAway: Bool { model.isPictureInPicture }
    @State private var chrome = PlayerChrome()

    var body: some View {
        GeometryReader { space in
            let insets = space.safeAreaInsets
            let size = CGSize(width: space.size.width + insets.leading + insets.trailing, height: space.size.height + insets.top + insets.bottom)
            let isWide = size.width > size.height
            Group {
                if isWide { wide(size, edge: max(14, insets.leading, insets.trailing)) } else { tall(size, top: max(insets.top, 14)) }
            }
            .frame(width: size.width, height: size.height)
            .ignoresSafeArea()
            .onChange(of: isWide, initial: true) { chrome.isWide = isWide }
            .onChange(of: Lift(isShown: isWide && chrome.isShown && !chrome.isLocked && !isAway, height: size.height), initial: true) { _, lift in
                model.setControlsOverlayVisible(lift.isShown, windowHeight: lift.height)
            }
        }
        .background(Theme.Panel.backdrop.ignoresSafeArea())
        .background(SystemVolume.Host().frame(width: 1, height: 1).opacity(0.01))
        .opacity(isAway ? 0 : 1).allowsHitTesting(!isAway).accessibilityHidden(isAway)
        .statusBarHidden(!isAway && (!chrome.isShown || chrome.isLocked))
        .persistentSystemOverlays(isAway ? .automatic : .hidden)
        .defersSystemGestures(on: isAway ? [] : .all)
        .environment(\.colorScheme, .dark)
        .task(id: chrome.idleKey(isPlaying: model.phase == .playing && !model.isPaused)) {
            guard chrome.hidesByItself, model.phase == .playing, !model.isPaused else { return }
            // The walk through the pages finds a button too slowly for the four seconds.
            let stay = UserDefaults.standard.double(forKey: "player.controlsStay")
            try? await Task.sleep(for: .seconds(stay > 0 ? stay : 4))
            if !Task.isCancelled { withAnimation(Motion.chrome) { chrome.isShown = false } }
        }
        .onChange(of: model.phase) { _, phase in
            if phase == .ended { withAnimation(Motion.chrome) { chrome.isShown = true } }
        }
        .onChange(of: model.request?.item?.ref) { chrome.scrub = nil }
        .onDisappear { model.setControlsOverlayVisible(false) }
    }

    private struct Lift: Equatable { let isShown: Bool, height: Double }

    private func wide(_ size: CGSize, edge: Double) -> some View {
        let isShown = chrome.isShown && !chrome.isLocked, inner = min(size.width - 2 * edge, 940)
        return ZStack {
            PlayerVideoView()
            // Below the title while that is there.
            if !isAway { FilmDanmaku(chrome: chrome, drop: isShown ? 56 : 0) }
            PlayerGestures(chrome: chrome, size: size, edge: edge)
            LinearGradient(colors: [Theme.Panel.shade.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 96).frame(maxHeight: .infinity, alignment: .top).opacity(isShown ? 1 : 0).allowsHitTesting(false)
            LinearGradient(colors: [.clear, Theme.Panel.shade.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                .frame(height: 160).frame(maxHeight: .infinity, alignment: .bottom).opacity(isShown ? 1 : 0).allowsHitTesting(false)
            PlayerState()
            ScrubTime(chrome: chrome)
            if isShown {
                PlayerTitle(chrome: chrome)
                    .padding(.trailing, chrome.panel == .more ? 312 : 0)
                    .padding(.horizontal, edge).padding(.top, 12)
                    .frame(maxHeight: .infinity, alignment: .top).transition(.opacity)
            }
            VStack(alignment: .trailing, spacing: 10) {
                Spacer()
                if chrome.panel != .more { EpisodePill() }
                if isShown {
                    switch chrome.panel {
                    case nil: PlayerBar(chrome: chrome).playerPanel().transition(.opacity.combined(with: .offset(y: 8)))
                    case .episodes: EpisodePanel(chrome: chrome).frame(height: 140).playerPanel().transition(.opacity.combined(with: .offset(y: 8)))
                    case .more: EmptyView()
                    }
                }
            }
            .frame(width: inner).padding(.bottom, 14)
            if isShown, chrome.panel == .more {
                MorePanel()
                    .frame(width: 300).playerPanel(0.94)
                    .padding(.vertical, 14).padding(.trailing, edge)
                    .frame(maxWidth: .infinity, alignment: .trailing).transition(.opacity.combined(with: .offset(x: 12)))
            }
            if chrome.isLocked, chrome.offersUnlock {
                RoundButton("lock.open.fill", "解锁") { withAnimation(Motion.chrome) { (chrome.isLocked, chrome.isShown, chrome.offersUnlock) = (false, true, false) } }
                    .padding(.leading, edge).frame(maxWidth: .infinity, alignment: .leading).transition(.opacity)
            }
            PlayerMessage(chrome: chrome)
        }
    }

    private func tall(_ size: CGSize, top: Double) -> some View {
        let film = CGSize(width: size.width, height: size.width * 9 / 16)
        return VStack(spacing: 0) {
            PlayerTitle(chrome: chrome).padding(.horizontal, 10).padding(.top, top).padding(.bottom, 6)
            ZStack {
                PlayerVideoView()
                if !isAway { FilmDanmaku(chrome: chrome, drop: 0) }
                PlayerGestures(chrome: chrome, size: film, edge: 14)
                PlayerState()
                ScrubTime(chrome: chrome)
                PlayerMessage(chrome: chrome)
            }
            .frame(width: film.width, height: film.height).clipped()
            // On a narrow phone they would lie on the buttons beside them, and the episodes are right below.
            PlayerBar(chrome: chrome, showsSteps: size.width >= 372).playerPanel().padding(.horizontal, 14).padding(.top, 14)
            EpisodePill().padding(.top, 10)
            if chrome.panel == .more { MorePanel() } else { EpisodePanel(chrome: chrome).frame(height: 150) }
            Spacer(minLength: 0)
        }
        .background(Theme.background)
    }
}

private extension View {
    func playerPanel(_ strength: Double = 0.84) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.large, style: .continuous)
        return background(Theme.Panel.surface.opacity(strength), in: shape)
            .overlay(shape.strokeBorder(Theme.Panel.ink.opacity(0.12), lineWidth: 0.75))
            .clipShape(shape)
            .shadow(color: Theme.Panel.shade.opacity(0.28), radius: 12, y: 8)
    }
}

@MainActor @Observable
final class PlayerChrome {
    enum Panel { case episodes, more }

    var isShown = true
    var isWide = true
    var isLocked = false
    var offersUnlock = false
    var panel: Panel?
    /// Where the finger is looking for a place, in seconds.
    var scrub: Double?
    var isFast = false
    /// The subtitle that was turned off.
    @ObservationIgnored var lastSubtitle: Int?
    var level: (symbol: String, value: Double, isLeading: Bool)?
    /// Counts what the viewer does, so that the controls stay a while after it.
    private(set) var touches = 0

    func touched() { touches += 1 }

    var hidesByItself: Bool { isWide && isShown && panel == nil && scrub == nil && !isLocked }
    func idleKey(isPlaying: Bool) -> Int { hidesByItself && isPlaying ? touches : -1 }

    func toggle(_ wanted: Panel) {
        withAnimation(Motion.chrome) { panel = panel == wanted ? nil : wanted }
        touched()
    }
}

// MARK: - Controls

private struct PlayerTitle: View {
    let chrome: PlayerChrome
    private var model: PlayerModel { .shared }

    var body: some View {
        HStack(spacing: 10) {
            RoundButton(chrome.isWide ? "chevron.left" : "chevron.down", "返回") { model.stop() }
            VStack(alignment: .leading, spacing: 1) {
                Text(model.request?.title ?? "").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                let item = model.request?.item
                let episode = item?.kind == .episode && item?.seriesTitle != nil ? item?.index.map { "第 \($0) 集　\(item?.title ?? "")" } : nil
                if let line = episode ?? model.request?.subtitle { Text(line).font(.system(size: 12)).foregroundStyle(Theme.Panel.text.opacity(0.72)).lineLimit(1) }
            }
            .foregroundStyle(Theme.Panel.text).shadow(color: Theme.Panel.shade.opacity(0.45), radius: 2)
            Spacer(minLength: 0)
            if model.canPictureInPicture { RoundButton("pip.enter", "画中画") { model.togglePictureInPicture() } }
            if chrome.isWide {
                RoundButton("lock.fill", "锁定") {
                    withAnimation(Motion.chrome) { (chrome.isLocked, chrome.panel) = (true, nil) }
                    model.osdMessage = "已锁定"
                }
            }
        }
        .frame(height: 44)
    }
}

/// Two rows, as on the Mac: the timeline above the buttons.
private struct PlayerBar: View {
    let chrome: PlayerChrome
    var showsSteps = true
    private var model: PlayerModel { .shared }
    private var launcher: PlaybackLauncher { .shared }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                time(chrome.scrub ?? model.position)
                Timeline(chrome: chrome)
                time(model.duration)
            }
            .frame(height: 32).padding(.horizontal, 8)
            ZStack {
                HStack(spacing: 0) {
                    let isOn = model.selectedSubtitle != nil, danmaku = DanmakuStore.shared
                    button(label: "弹幕") { danmaku.enabled.toggle() } icon: { Image(systemName: danmaku.enabled ? "text.bubble.fill" : "text.bubble") }
                        .opacity(danmaku.enabled ? 1 : 0.45).accessibilityValue(danmaku.enabled ? "开" : "关")
                    button(label: "字幕") { subtitles(isOn) } icon: { PlayerGlyph(.subtitle, size: 22) }
                        .opacity(isOn ? 1 : 0.45).disabled(!model.tracks.contains { $0.kind == .subtitle })
                    Spacer()
                    if launcher.queue.count > 1, chrome.isWide {
                        button(label: "选集") { chrome.toggle(.episodes) } icon: { Image(systemName: "rectangle.stack.fill") }
                    }
                    if chrome.isWide {
                        button(label: "倍速") { chrome.toggle(.more) } icon: { Text(verbatim: Self.rate(model.speed)).font(.system(size: 15, weight: .semibold)).monospacedDigit() }
                    }
                    button(label: "更多", isOn: chrome.panel == .more) { chrome.toggle(.more) } icon: { Image(systemName: "slider.horizontal.3") }
                    if !Rotation.isFree {
                        button(label: chrome.isWide ? "竖屏" : "横屏") {
                            chrome.panel = nil
                            Rotation.turn(wide: !chrome.isWide)
                        } icon: { Image(systemName: chrome.isWide ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") }
                    }
                }
                HStack(spacing: 8) {
                    if showsSteps, launcher.queue.count > 1 {
                        button(label: "上一集") { Task { try? await launcher.previous() } } icon: { Image(systemName: "backward.end.fill") }
                            .disabled(!launcher.hasPrevious).opacity(launcher.hasPrevious ? 1 : 0.35)
                    }
                    Button {
                        model.togglePause()
                        chrome.touched()
                    } label: {
                        Image(systemName: model.showsPlay ? "play.fill" : "pause.fill")
                            .font(.system(size: 18, weight: .semibold)).contentTransition(.symbolEffect(.replace.offUp))
                            .foregroundStyle(Theme.Panel.onText).frame(width: 44, height: 44).background(Theme.Panel.text, in: Circle())
                    }
                    .buttonStyle(PressStyle(scale: 0.9)).accessibilityLabel(model.showsPlay ? "播放" : "暂停")
                    if showsSteps, launcher.queue.count > 1 {
                        button(label: "下一集") { Task { try? await launcher.next() } } icon: { Image(systemName: "forward.end.fill") }
                            .disabled(!launcher.hasNext).opacity(launcher.hasNext ? 1 : 0.35)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 4)
        .frame(height: 92)
    }

    static func rate(_ speed: Double) -> String { speed.formatted(.number.precision(.fractionLength(0...2))) + "×" }

    private func time(_ seconds: Double) -> some View {
        Text(Format.clock(seconds)).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.Panel.text.opacity(0.72)).fixedSize()
    }

    private func button(label: String, isOn: Bool = false, action: @escaping () -> Void, @ViewBuilder icon: () -> some View) -> some View {
        Button {
            action()
            chrome.touched()
        } label: {
            icon().font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.Panel.text).frame(width: 44, height: 44)
                .background(Theme.Panel.ink.opacity(isOn ? 0.14 : 0), in: Circle()).contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.88)).accessibilityLabel(label)
    }

    /// Off, and on again with the track there was.
    private func subtitles(_ isOn: Bool) {
        if isOn {
            chrome.lastSubtitle = model.selectedSubtitle?.id
            model.selectTrack(.subtitle, id: nil)
        } else {
            let all = model.tracks.filter { $0.kind == .subtitle }
            model.selectTrack(.subtitle, id: all.first { $0.id == chrome.lastSubtitle }?.id ?? all.first { $0.isDefault }?.id ?? all.first?.id)
        }
    }
}

private struct Timeline: View {
    let chrome: PlayerChrome
    private var model: PlayerModel { .shared }

    var body: some View {
        GeometryReader { space in
            let width = space.size.width, length = max(model.duration, 0.1)
            let at = min(max((chrome.scrub ?? model.position) / length, 0), 1), ready = min((model.position + model.buffered) / length, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.Panel.ink.opacity(0.24)).frame(height: 4)
                Capsule().fill(Theme.Panel.ink.opacity(0.22)).frame(width: width * ready, height: 4)
                Capsule().fill(Theme.Panel.text).frame(width: width * at, height: 4)
                Circle().fill(Theme.Panel.text).frame(width: 14, height: 14)
                    .scaleEffect(chrome.scrub == nil ? 1 : 1.35).shadow(color: Theme.Panel.shade.opacity(0.4), radius: 3, y: 1)
                    .offset(x: width * at - 7).animation(Motion.tooltip, value: chrome.scrub == nil)
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                guard model.duration > 0 else { return }
                chrome.scrub = min(max(drag.location.x / width, 0), 1) * model.duration
            }.onEnded { _ in chrome.finishScrub() })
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

private struct EpisodePanel: View {
    let chrome: PlayerChrome
    private var launcher: PlaybackLauncher { .shared }

    var body: some View {
        ScrollViewReader { reader in
            VStack(alignment: .leading, spacing: 7) {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        ForEach(Array(launcher.queue.enumerated()), id: \.element.id) { index, episode in
                            EpisodeCover(episode: episode, size: CGSize(width: 158, height: 89), isPlaying: index == launcher.queueIndex, corner: Radius.small) {
                                Task {
                                    do { try await launcher.jump(to: index) } catch { PlayerModel.shared.osdMessage = "无法播放：\(error.localizedDescription)" }
                                }
                                withAnimation(Motion.chrome) { chrome.panel = nil }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                }
                .scrollIndicators(.hidden).frame(height: 89)
                if let current = launcher.current {
                    Text([current.index.map { "第 \($0) 集" }, current.title].compactMap { $0 }.joined(separator: "　"))
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.Panel.text).lineLimit(1).padding(.horizontal, 16)
                }
            }
            .padding(.top, 12)
            .frame(maxHeight: .infinity, alignment: .top)
            .task(id: launcher.current?.id) {
                if let id = launcher.current?.id { reader.scrollTo(id, anchor: .center) }
            }
        }
    }
}

private struct MorePanel: View {
    private var model: PlayerModel { .shared }
    private var danmaku: DanmakuStore { .shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                section("倍速", value: PlayerBar.rate(model.speed)) { SpeedRuler() }
                tracks(.subtitle, "字幕")
                tracks(.audio, "音轨")
                section("弹幕", note: danmaku.statusLine) {
                    choices([0.25, 0.5, 0.75, 1], isOn: { abs(danmaku.area - $0) < 0.01 }, name: Self.area) { danmaku.area = $0 }
                    VStack(spacing: 0) {
                        row("繁体转简体", isOn: danmaku.simplifiedChinese) { danmaku.simplifiedChinese.toggle() }
                        if danmaku.hasProblem { row("重新加载", isOn: false) { danmaku.reload() } }
                    }
                    .background(Theme.Panel.fill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                }
                section("画面") {
                    choices(VideoZoomMode.allCases, isOn: { model.videoZoomMode == $0 }, name: name) { model.setVideoZoomMode($0) }
                }
            }
            .padding(14)
        }
        .scrollIndicators(.hidden)
    }

    /// How much of the picture danmaku may cover, from the top.
    private static func area(_ share: Double) -> String {
        switch share {
        case 0.25: "1/4 屏"
        case 0.5: "半屏"
        case 0.75: "3/4 屏"
        default: "全屏"
        }
    }

    private func choices<Choice: Hashable>(_ all: [Choice], isOn: @escaping (Choice) -> Bool, name: @escaping (Choice) -> String,
                                           pick: @escaping (Choice) -> Void) -> some View {
        HStack(spacing: 0) {
            ForEach(all, id: \.self) { choice in
                Button { pick(choice) } label: {
                    Text(name(choice)).font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.Panel.text.opacity(isOn(choice) ? 1 : 0.76))
                        .frame(maxWidth: .infinity).frame(height: 34)
                        .background(Theme.Panel.ink.opacity(isOn(choice) ? 0.18 : 0), in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(isOn(choice) ? .isSelected : [])
            }
        }
        .padding(3).background(Theme.Panel.fill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    private func name(_ mode: VideoZoomMode) -> String {
        switch mode {
        case .fit: "适应"
        case .fill: "铺满"
        case .aspect16x9: "16:9"
        case .aspect4x3: "4:3"
        }
    }

    private func section(_ title: String, value: String? = nil, note: String? = nil, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Panel.text.opacity(0.76))
                Spacer()
                if let value { Text(value).font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundStyle(Theme.Panel.text) }
                if let note { Text(note).font(.system(size: 12)).foregroundStyle(Theme.Panel.text.opacity(0.6)).lineLimit(1) }
            }
            content()
        }
    }

    @ViewBuilder private func tracks(_ kind: Track.Kind, _ title: String) -> some View {
        let all = model.tracks.filter { $0.kind == kind }
        // One sound track leaves nothing to choose.
        if all.count > (kind == .audio ? 1 : 0) {
            section(title) {
                VStack(spacing: 0) {
                    if kind == .subtitle { row("关闭", isOn: !all.contains(where: \.isSelected)) { model.selectTrack(kind, id: nil) } }
                    ForEach(all) { track in row(track.displayTitle, isOn: track.isSelected) { model.selectTrack(kind, id: track.id) } }
                }
                .background(Theme.Panel.fill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            }
        }
    }

    private func row(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(.system(size: 14)).lineLimit(1)
                Spacer(minLength: 8)
                if isOn { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)) }
            }
            .foregroundStyle(Theme.Panel.text.opacity(isOn ? 1 : 0.76)).padding(.horizontal, 12).frame(height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Drawn to the side, from half to three times the speed.
private struct SpeedRuler: View {
    private var model: PlayerModel { .shared }
    @State private var start: Double?
    private static let unit = 130.0

    var body: some View {
        let speed = min(max(model.speed, 0.5), 3)
        Canvas { context, size in
            for tick in 0...25 {
                let isMajor = tick % 5 == 0, x = size.width / 2 + (Double(tick) / 10 + 0.5 - speed) * Self.unit
                let height = isMajor ? 20.0 : 9
                context.fill(Path(CGRect(x: x - 0.75, y: size.height - 10 - height, width: 1.5, height: height)),
                             with: .color(Theme.Panel.ink.opacity(isMajor ? 0.7 : 0.4)))
            }
            context.fill(Path(roundedRect: CGRect(x: size.width / 2 - 1.5, y: 8, width: 3, height: size.height - 16), cornerRadius: 1.5), with: .color(Theme.Panel.text))
        }
        .frame(height: 40)
        .background(Theme.Panel.fill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 3).onChanged { drag in
            let from = start ?? speed
            start = from
            let wanted = (min(max(from - drag.translation.width / Self.unit, 0.5), 3) * 10).rounded() / 10
            if wanted != model.speed { model.setSpeed(wanted) }
        }.onEnded { _ in start = nil })
        .sensoryFeedback(.selection, trigger: model.speed)
        .accessibilityElement().accessibilityLabel("倍速").accessibilityValue(PlayerBar.rate(speed))
        .accessibilityAdjustableAction { model.setSpeed(min(max(speed + ($0 == .increment ? 0.1 : -0.1), 0.5), 3)) }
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
    private var model: PlayerModel { .shared }

    var body: some View {
        if case .failed(let message) = model.phase {
            VStack(spacing: 12) {
                Text("无法播放").font(.system(size: 16, weight: .semibold))
                Text(message).font(.system(size: 13)).foregroundStyle(Theme.Panel.text.opacity(0.76)).multilineTextAlignment(.center).lineLimit(4)
                HStack(spacing: 10) {
                    Button("重试") { model.retry() }.buttonStyle(.borderedProminent).tint(Theme.Panel.text).foregroundStyle(Theme.Panel.onText)
                    Button("关闭") { model.stop() }.buttonStyle(.bordered).tint(Theme.Panel.text)
                }
            }
            .foregroundStyle(Theme.Panel.text).padding(20).frame(maxWidth: 340).playerPanel(0.94)
        } else if model.phase == .loading || model.phase == .buffering || model.isBuffering {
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
                Button { model.cancelEpisodeAction() } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 40, height: 44) }
                    .accessibilityLabel("取消")
            }
            .buttonStyle(.plain).foregroundStyle(Theme.Panel.text)
            .background(alignment: .leading) {
                GeometryReader { Theme.Panel.ink.opacity(0.16).frame(width: $0.size.width * model.episodeActionProgress) }
            }
            .clipShape(Capsule()).glass(Capsule(), strength: 0.7).transition(.opacity)
        }
    }

    private func title(_ action: EpisodeAction) -> String {
        switch action {
        case .skip(let marker): marker.kind == .intro ? "跳过片头" : "跳过片尾"
        case .next: "播放下一集"
        }
    }
}

/// What the player says, the doubled speed, and the level under the finger.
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

private extension View {
    func pill() -> some View {
        font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.Panel.text).lineLimit(1)
            .padding(.horizontal, 15).frame(height: 36).glass(Capsule(), strength: 0.7).transition(.opacity.combined(with: .offset(y: -8)))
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

    var body: some View {
        Color.clear.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged(moved).onEnded(ended))
            .overlay { hopMark }
            .overlay(alignment: chrome.level?.isLeading == false ? .trailing : .leading) { levelMark }
            .accessibilityElement().accessibilityLabel("画面").accessibilityAddTraits(.isButton)
            .accessibilityAction { withAnimation(Motion.chrome) { chrome.isShown.toggle() } }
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
                withAnimation(Motion.chrome) { (chrome.isShown, chrome.panel) = (true, nil) }
            } else if chrome.isWide, drag.startLocation.y > 24 {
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

    private func tapped(_ place: CGPoint) {
        let side = place.x < size.width * 0.36 ? -1.0 : place.x > size.width * 0.64 ? 1.0 : 0
        let isDouble = Date().timeIntervalSince(lastTap) < 0.3
        if isDouble, side == 0 {
            tapping?.cancel()
            lastTap = .distantPast
            return model.togglePause()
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
            withAnimation(Motion.chrome) {
                if chrome.panel != nil { chrome.panel = nil } else if chrome.isWide { chrome.isShown.toggle() }
            }
        }
    }

    private func offerUnlock() {
        withAnimation(Motion.chrome) { chrome.offersUnlock = true }
        tapping?.cancel()
        tapping = Task {
            try? await Task.sleep(for: .seconds(2.2))
            if !Task.isCancelled { withAnimation(Motion.chrome) { chrome.offersUnlock = false } }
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
