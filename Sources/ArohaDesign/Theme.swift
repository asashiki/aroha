import SwiftUI
import ArohaCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// CONTRACT (base tokens, ported from v1's ThemeColors .system palette). The UI work package extends this module with
// components (poster cards, shelves, chips, image loading); plugins may use any of it.

public extension Color {
    init(rgb: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255,
                  blue: Double(rgb & 0xFF) / 255, opacity: opacity)
    }
    /// "#RRGGBB" → Color (manifest tints).
    init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        self.init(rgb: UInt32(s, radix: 16) ?? 0x888888)
    }
    /// Light/dark adaptive colour.
    init(light: Color, dark: Color) {
        #if os(macOS)
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(dark) : NSColor(light)
        })
        #else
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light) })
        #endif
    }
}

public extension Image {
    init(platformImage: PlatformImage) {
        #if os(macOS)
        self.init(nsImage: platformImage)
        #else
        self.init(uiImage: platformImage)
        #endif
    }
}

/// Colours by purpose, from the skin in use.
@MainActor
public enum Theme {
    private static var skin: Skin { ThemeState.shared.skin }

    public static var background: Color { skin.background.color }
    public static var sidebar: Color { skin.sidebar.color }
    public static var onBackground: Color { skin.text.color }
    public static var secondaryText: Color { skin.secondaryText.color }
    public static var tertiaryText: Color { skin.tertiaryText.color }
    public static var primary: Color { skin.text.color }
    public static var onPrimary: Color { skin.onText.color }
    public static var outline: Color { skin.outline.color }
    public static var divider: Color { skin.divider.color }
    public static var surfaceLow: Color { skin.surfaceLow.color }
    public static var surface: Color { skin.surface.color }
    public static var surfaceHover: Color { skin.surfaceHover.color }
    public static var surfaceHigh: Color { skin.surfaceHigh.color }
    public static var surfaceHighest: Color { skin.surfaceHighest.color }
    public static var accent: Color { skin.accent.color }
    public static var onAccent: Color { skin.onAccent.color }
    public static var accentSoft: Color { skin.accentSoft.color }
    public static var accentBorder: Color { skin.accentBorder.color }

    // The same in every skin, because they mean something.
    public nonisolated static let error = Color(light: Color(rgb: 0xFF3B30), dark: Color(rgb: 0xFF453A))

    public static var cornerRadius: CGFloat { Radius.scaled(8) }
    public static var cardCornerRadius: CGFloat { Radius.scaled(6) }

    /// The player and its panels. Always dark, whatever the appearance of the app.
    public enum Panel {
        /// Titles and values. Weaker text is this at a lower opacity.
        public static let text = Color(rgb: 0xF5F5F7)
        /// Rows of a menu, their icons, and the choices in a row of buttons.
        public static let rowText = Color(rgb: 0xF5F5F7, opacity: 0.90)
        public static let rowIcon = Color(rgb: 0xF5F5F7, opacity: 0.80)
        public static let choiceText = Color(rgb: 0xF5F5F7, opacity: 0.82)
        /// On something filled with `text`.
        public static let onText = Color(rgb: 0x111114)
        /// Lines, fills and labels are this at some opacity.
        public static let ink = Color.white
        public static let label = Color.white.opacity(0.84)
        public static let fill = Color.white.opacity(0.08)
        public static let divider = Color.white.opacity(0.09)
        /// Shadows and what darkens the picture behind controls.
        public static let shade = Color.black
        /// Behind the video.
        public static let backdrop = Color.black
        /// The panel itself, at the opacity its place needs.
        @MainActor public static var surface: Color { ThemeState.shared.skin.panel }
        public static let message = Color(rgb: 0x101016, opacity: 0.72)
        public static let timeLabel = Color(rgb: 0x0F0F12, opacity: 0.72)
        public static let badge = Color(rgb: 0x1C1C20)

        // For AppKit views.
        #if os(macOS)
        public static let textNS = NSColor(srgbRed: 0xF5 / 255, green: 0xF5 / 255, blue: 0xF7 / 255, alpha: 1)
        public static let route = NSColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 0.86)
        @MainActor public static var routeActive: NSColor { NSColor(ThemeState.shared.skin.accent.dark) }
        #endif
    }

    /// What lies on a poster or still. The same in light and dark, because the picture is.
    public enum Artwork {
        public static let ink = Color.white
        public static let shade = Color.black
        public static let badge = Color(rgb: 0x0F101C)
        public static let onBadge = Color(rgb: 0xF5F3EE)
    }
}

/// Unified translucent obsidian frosted glass panel used by player chrome, popovers, and HUDs.
public struct FrostedPanel: ViewModifier {
    public var cornerRadius: CGFloat
    public init(cornerRadius: CGFloat = Radius.panel) { self.cornerRadius = cornerRadius }
    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(Theme.Panel.surface.opacity(0.70), in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.strokeBorder(Theme.Panel.ink.opacity(0.11), lineWidth: 1))
            .shadow(color: Theme.Panel.shade.opacity(0.32), radius: 18, y: 8)
            .environment(\.colorScheme, .dark)
    }
}

public extension View {
    func frostedPanel(cornerRadius: CGFloat = Radius.panel) -> some View {
        modifier(FrostedPanel(cornerRadius: cornerRadius))
    }
}
