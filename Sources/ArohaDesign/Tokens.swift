import SwiftUI
import Observation
import ArohaCore

/// Corner radii (v1's `Radius`).
public enum Radius {
    public static let extraSmall: CGFloat = 6
    public static let small: CGFloat = 10
    public static let medium: CGFloat = 14
    public static let large: CGFloat = 20
}

/// Artwork shapes of cards.
public enum CardShape: Sendable, Hashable {
    case poster, square, wide
    /// width / height
    public var aspect: CGFloat {
        switch self {
        case .poster: 2.0 / 3.0
        case .square: 1
        case .wide: 16.0 / 9.0
        }
    }
}

/// Layout metrics of the Mac window (v1 `Dimens.of(.regular)` on macOS).
public struct Dimens: Sendable, Equatable {
    public var screenPadding: CGFloat = 24
    public var gutter: CGFloat = 16
    public var sectionSpacing: CGFloat = 22
    public var headingGap: CGFloat = 10
    public var focusRoom: CGFloat = 6
    public var posterWidth: CGFloat = 132

    public init(density: PosterDensity = .current) {
        switch density {
        case .compact: posterWidth = 112; gutter = 14
        case .regular: posterWidth = 132
        case .large: posterWidth = 164; gutter = 18
        }
    }

    public func cardWidth(_ shape: CardShape) -> CGFloat {
        switch shape {
        case .poster: posterWidth
        case .square: posterWidth * 1.2
        case .wide: posterWidth * 1.9
        }
    }

    /// Columns of a grid `width` wide: as many cards of at least ~posterWidth as fit.
    public func gridColumns(width: CGFloat, shape: CardShape) -> (count: Int, cell: CGFloat) {
        let minimum = cardWidth(shape)
        let count = max(Int((width + gutter) / (minimum + gutter)), 1)
        let cell = max((width - CGFloat(count - 1) * gutter) / CGFloat(count), 0)
        return (count, floor(cell))
    }
}

public enum PosterDensity: String, CaseIterable, Sendable {
    case compact, regular, large
    public var label: String {
        switch self {
        case .compact: "紧凑"
        case .regular: "标准"
        case .large: "大"
        }
    }
    public static var current: PosterDensity {
        PosterDensity(rawValue: Settings.string(.posterDensity, default: "regular")) ?? .regular
    }
}

public enum ArtworkQuality: String, CaseIterable, Identifiable, Sendable {
    case standard, high, original

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .standard: "标准"
        case .high: "高清"
        case .original: "原图"
        }
    }

    public static var current: ArtworkQuality {
        ArtworkQuality(rawValue: Settings.string(.artworkQuality, default: "high")) ?? .high
    }
}

/// Selectable app accent theme; defaults to timeless Monochrome (`极简黑白`).
public enum ThemeAccent: String, CaseIterable, Identifiable, Sendable {
    case monochrome, azure, amber

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .monochrome: "极简黑白"
        case .azure: "晴空蔚蓝"
        case .amber: "午夜暖金"
        }
    }

    public var swatchColor: Color {
        switch self {
        case .monochrome: Color(light: Color(rgb: 0x18181B), dark: Color(rgb: 0xF5F5F7))
        case .azure: Color(light: Color(rgb: 0x1D6FEB), dark: Color(rgb: 0x4B9BFF))
        case .amber: Color(light: Color(rgb: 0xB86B11), dark: Color(rgb: 0xF5B942))
        }
    }
}

/// Live observable theme accent state persisted to `SettingKey.themeAccent`.
@MainActor @Observable
public final class ThemeState {
    public static let shared = ThemeState()

    public var accent: ThemeAccent {
        didSet {
            guard accent != oldValue else { return }
            Settings.set(.themeAccent, accent.rawValue)
        }
    }

    public init() {
        self.accent = ThemeAccent(rawValue: Settings.string(.themeAccent, default: ThemeAccent.monochrome.rawValue)) ?? .monochrome
    }
}

public extension EnvironmentValues {
    @Entry var dimens: Dimens = Dimens(density: .regular)
}

public extension Theme {
    /// v1 secondary roles under their v1 names.
    static var onSurfaceVariant: Color { tertiaryText }
    static var scrim: Color { .black }
    static let live = Color(rgb: 0xE5251B)
}

public extension EnvironmentValues {
    /// Settings → 外观 → 显示已看标记.
    @Entry var showsWatchedBadges: Bool = true
}
