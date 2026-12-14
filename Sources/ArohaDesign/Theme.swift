import SwiftUI
import AppKit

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
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(dark) : NSColor(light)
        })
    }
}

public enum Theme {
    public static let background = Color(light: Color(rgb: 0xF7F5F0), dark: Color(rgb: 0x0B0C14))
    public static let sidebar = Color(light: Color(rgb: 0xEDE9E0), dark: Color(rgb: 0x11121D))
    public static let onBackground = Color(light: Color(rgb: 0x181826), dark: Color(rgb: 0xF5F3EE))
    public static let secondaryText = Color(light: Color(rgb: 0x4A4A5C), dark: Color(rgb: 0xF5F3EE, opacity: 0.78))
    public static let tertiaryText = Color(light: Color(rgb: 0x78788C), dark: Color(rgb: 0x989CB2))
    public static let primary = Color(light: Color(rgb: 0x181826), dark: Color(rgb: 0xF5F3EE))
    public static let onPrimary = Color(light: Color(rgb: 0xFFFDF8), dark: Color(rgb: 0x121018))
    public static let outline = Color(light: Color.black.opacity(0.09), dark: Color.white.opacity(0.08))
    public static let divider = Color(light: Color.black.opacity(0.07), dark: Color.white.opacity(0.07))
    public static let surfaceLow = Color(light: Color(rgb: 0xF2EFE8), dark: Color(rgb: 0x131420))
    public static let surface = Color(light: Color(rgb: 0xFDFCF9), dark: Color(rgb: 0x161824))
    public static let surfaceHover = Color(light: Color(rgb: 0xEAE5DB), dark: Color(rgb: 0x1D2030))
    public static let surfaceHigh = Color(light: Color(rgb: 0xE4DFD4), dark: Color(rgb: 0x232638))
    public static let surfaceHighest = Color(light: Color(rgb: 0xD8D2C5), dark: Color(rgb: 0x2E3247))
    public static let error = Color(light: Color(rgb: 0xFF3B30), dark: Color(rgb: 0xFF453A))
    /// Midnight Tube cathode honey-gold accent.
    public static let accent = Color(light: Color(rgb: 0xB86B11), dark: Color(rgb: 0xF5B942))
    public static let onAccent = Color(light: Color(rgb: 0xFFFDF8), dark: Color(rgb: 0x121018))
    public static let accentSoft = Color(light: Color(rgb: 0xB86B11, opacity: 0.14), dark: Color(rgb: 0xF5B942, opacity: 0.14))
    public static let accentBorder = Color(light: Color(rgb: 0xB86B11, opacity: 0.32), dark: Color(rgb: 0xF5B942, opacity: 0.32))

    public static let cornerRadius: CGFloat = 8
    public static let cardCornerRadius: CGFloat = 6
}

/// Unified translucent obsidian frosted glass panel used by player chrome, popovers, and HUDs.
public struct FrostedPanel: ViewModifier {
    public var cornerRadius: CGFloat
    public init(cornerRadius: CGFloat = 16) { self.cornerRadius = cornerRadius }
    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(Color(rgb: 0x0F101C, opacity: 0.68), in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.32), radius: 18, y: 8)
            .environment(\.colorScheme, .dark)
    }
}

public extension View {
    func frostedPanel(cornerRadius: CGFloat = 16) -> some View {
        modifier(FrostedPanel(cornerRadius: cornerRadius))
    }
}
