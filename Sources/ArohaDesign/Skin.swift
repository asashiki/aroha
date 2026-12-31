import SwiftUI
import Observation
import ArohaCore

/// Everything a skin decides: colours and how round corners are. Sizes and animations are the same in all of them, so that
/// a page is laid out and moves alike whatever it looks like. Views never ask for a skin, they use `Theme` and `Radius`.
public struct Skin: Identifiable, Sendable {
    /// One colour for the light and one for the dark appearance.
    public struct Tone: Sendable {
        public let light: Color
        public let dark: Color
        /// Follows the appearance.
        let color: Color

        public init(_ light: Color, _ dark: Color) {
            self.light = light; self.dark = dark
            color = Color(light: light, dark: dark)
        }
        public init(_ light: UInt32, _ dark: UInt32) { self.init(Color(rgb: light), Color(rgb: dark)) }

        func opacity(_ light: Double, _ dark: Double) -> Tone { Tone(self.light.opacity(light), self.dark.opacity(dark)) }
    }

    public let id: String
    public let name: String

    // The page, from the back to the front.
    public var background: Tone
    public var sidebar: Tone
    public var surfaceLow: Tone
    public var surface: Tone
    public var surfaceHover: Tone
    public var surfaceHigh: Tone
    public var surfaceHighest: Tone

    public var text: Tone
    public var secondaryText: Tone
    public var tertiaryText: Tone
    /// On something filled with `text`.
    public var onText: Tone
    public var outline: Tone
    public var divider: Tone

    public var accent: Tone
    /// On something filled with `accent`.
    public var onAccent: Tone
    public var accentSoft: Tone
    public var accentBorder: Tone

    /// Panels over the film, which are dark in every appearance. Their text is always light.
    public var panel: Color
    /// 1 = the corners of the default skin.
    public var roundness: CGFloat
    /// Behind the pages, only fetched while the skin is in use.
    public var picture: (@MainActor @Sendable () async -> PlatformImage?)?
    public var pictureOpacity = 0.2
    /// The module that brought it.
    var owner = ""

    public init(id: String, name: String, background: Tone, sidebar: Tone, surfaceLow: Tone, surface: Tone, surfaceHover: Tone,
                surfaceHigh: Tone, surfaceHighest: Tone, text: Tone, secondaryText: Tone, tertiaryText: Tone,
                onText: Tone = Tone(0xFFFFFF, 0x111114), outline: Tone = Tone(.black.opacity(0.09), .white.opacity(0.08)),
                divider: Tone = Tone(.black.opacity(0.07), .white.opacity(0.07)), accent: Tone, onAccent: Tone,
                accentSoft: Tone? = nil, accentBorder: Tone? = nil, panel: Color, roundness: CGFloat = 1) {
        self.id = id; self.name = name
        self.background = background; self.sidebar = sidebar; self.surfaceLow = surfaceLow; self.surface = surface
        self.surfaceHover = surfaceHover; self.surfaceHigh = surfaceHigh; self.surfaceHighest = surfaceHighest
        self.text = text; self.secondaryText = secondaryText; self.tertiaryText = tertiaryText; self.onText = onText
        self.outline = outline; self.divider = divider
        self.accent = accent; self.onAccent = onAccent
        self.accentSoft = accentSoft ?? accent.opacity(0.12, 0.14)
        self.accentBorder = accentBorder ?? accent.opacity(0.28, 0.30)
        self.panel = panel; self.roundness = roundness
    }
}

public extension Skin {
    /// Graphite and paper without a colour of its own. What Aroha looks like unless somebody chooses otherwise.
    static let monochrome = Skin(
        id: "monochrome", name: "极简黑白",
        background: Tone(0xF6F6F7, 0x0F0F12), sidebar: Tone(0xECECEE, 0x161619), surfaceLow: Tone(0xF1F1F3, 0x141418),
        surface: Tone(0xFFFFFF, 0x1C1C20), surfaceHover: Tone(0xEAEAEF, 0x242429), surfaceHigh: Tone(0xE3E3E8, 0x2A2A30),
        surfaceHighest: Tone(0xD5D5DC, 0x35353D),
        text: Tone(0x141417, 0xF5F5F7), secondaryText: Tone(Color(rgb: 0x52525B), Color(rgb: 0xF5F5F7, opacity: 0.76)),
        tertiaryText: Tone(0x71717A, 0x8E8E98),
        accent: Tone(0x18181B, 0xF5F5F7), onAccent: Tone(0xFFFFFF, 0x111114),
        accentSoft: Tone(.black.opacity(0.07), .white.opacity(0.10)), accentBorder: Tone(.black.opacity(0.14), .white.opacity(0.15)),
        panel: Color(rgb: 0x111115))
}

/// The skin in use. Whatever reads a colour of `Theme` while it draws is drawn again when it changes.
@MainActor @Observable
public final class ThemeState {
    public static let shared = ThemeState()

    /// The app's own, then those of modules that are on.
    public private(set) var skins = [Skin.monochrome]
    public private(set) var skin = Skin.monochrome
    /// Stays when the module that brings the skin is off, so that the skin comes back with it.
    @ObservationIgnored private var choice: String
    @ObservationIgnored private let defaults: UserDefaults
    /// Of the skin in use, once it is loaded.
    public private(set) var picture: PlatformImage?
    @ObservationIgnored private var loading: Task<Void, Never>?

    init(defaults: UserDefaults = Settings.defaults) {
        self.defaults = defaults
        choice = defaults.string(forKey: SettingKey.skin.rawValue) ?? Skin.monochrome.id
        settle()
    }

    public func choose(_ id: String) {
        guard skins.contains(where: { $0.id == id }) else { return }
        choice = id
        defaults.set(id, forKey: SettingKey.skin.rawValue)
        settle()
    }

    /// After the settings were replaced, by a backup.
    public func reload() {
        choice = defaults.string(forKey: SettingKey.skin.rawValue) ?? Skin.monochrome.id
        settle()
    }

    /// False: the id belongs to another skin.
    @discardableResult
    public func add(_ skin: Skin, owner: String) -> Bool {
        guard !skins.contains(where: { $0.id == skin.id }) else { return false }
        var skin = skin
        skin.owner = owner
        skins.append(skin)
        settle()
        return true
    }

    public func remove(owner: String) {
        guard !owner.isEmpty, skins.contains(where: { $0.owner == owner }) else { return }
        skins.removeAll { $0.owner == owner }
        settle()
    }

    private func settle() {
        let wanted = skins.first { $0.id == choice } ?? .monochrome
        guard wanted.id != skin.id else { return }
        skin = wanted
        picture = nil
        loading?.cancel()
        loading = wanted.picture.map { load in
            Task { [weak self] in
                let found = await load()
                if !Task.isCancelled { self?.picture = found }
            }
        }
    }
}

/// What a page of the main window lies on: the colour of the skin, and its picture when it has one. Every page has its own,
/// so that nothing shines through while one takes the place of another.
public struct PageBackground: View {
    public init() {}

    public var body: some View {
        let state = ThemeState.shared
        Theme.background.overlay {
            if let picture = state.picture {
                // In front of a colour that has the size: a picture that fills would make the page larger.
                Image(platformImage: picture).resizable().scaledToFill().opacity(state.skin.pictureOpacity).accessibilityHidden(true)
            }
        }
        .clipped()
        .allowsHitTesting(false)
    }
}

/// A small window in the colours of a skin, for choosing one.
public struct SkinPreview: View {
    let skin: Skin
    public init(skin: Skin) { self.skin = skin }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6 * skin.roundness, style: .continuous)
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Capsule().fill(skin.accent.color).frame(width: 13, height: 3)
                ForEach(0..<2, id: \.self) { _ in Capsule().fill(skin.tertiaryText.color.opacity(0.5)).frame(width: 11, height: 3) }
                Spacer(minLength: 0)
            }
            .padding(5)
            .background(skin.sidebar.color)
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(skin.text.color).frame(width: 22, height: 3)
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 2 * skin.roundness, style: .continuous).fill(skin.surfaceHighest.color)
                    }
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(skin.background.color)
        }
        .frame(width: 78, height: 48)
        .clipShape(shape)
        .overlay(shape.strokeBorder(skin.outline.color, lineWidth: 1))
    }
}
