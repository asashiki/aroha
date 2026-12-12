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
    public static let background = Color(light: Color(rgb: 0xF6F7F9), dark: Color(rgb: 0x0E0F12))
    public static let sidebar = Color(light: Color(rgb: 0xECEEF2), dark: Color(rgb: 0x141519))
    public static let onBackground = Color(light: .black, dark: .white)
    public static let secondaryText = Color(light: Color(rgb: 0x1C1C1E, opacity: 0.84), dark: Color(rgb: 0xEBEBF5, opacity: 0.78))
    public static let tertiaryText = Color(light: Color(rgb: 0x3C3C43, opacity: 0.78), dark: Color(rgb: 0xEBEBF5, opacity: 0.6))
    public static let primary = Color(light: .black, dark: .white)
    public static let onPrimary = Color(light: .white, dark: .black)
    public static let outline = Color(light: Color.black.opacity(0.09), dark: Color.white.opacity(0.09))
    public static let divider = Color(light: Color.black.opacity(0.07), dark: Color.white.opacity(0.07))
    public static let surfaceLow = Color(light: Color(rgb: 0xF1F3F6), dark: Color(rgb: 0x15161B))
    public static let surface = Color(light: Color(rgb: 0xFFFFFF), dark: Color(rgb: 0x1A1C22))
    public static let surfaceHover = Color(light: Color(rgb: 0xEEF0F5), dark: Color(rgb: 0x22252D))
    public static let surfaceHigh = Color(light: Color(rgb: 0xE4E7EE), dark: Color(rgb: 0x2A2D36))
    public static let surfaceHighest = Color(light: Color(rgb: 0xD5D9E2), dark: Color(rgb: 0x363A46))
    public static let error = Color(light: Color(rgb: 0xFF3B30), dark: Color(rgb: 0xFF453A))
    /// Aroha Azure — restrained single accent.
    public static let accent = Color(light: Color(rgb: 0x1D6FEB), dark: Color(rgb: 0x4B9BFF))

    public static let cornerRadius: CGFloat = 8
    public static let cardCornerRadius: CGFloat = 6
}

/// Deep obsidian frosted panel used by player popovers and HUDs.
public struct FrostedPanel: ViewModifier {
    public init() {}
    public func body(content: Content) -> some View {
        content
            .background(Color(rgb: 0x14151A, opacity: 0.78), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.10), lineWidth: 1))
            .environment(\.colorScheme, .dark)
    }
}

public extension View {
    func frostedPanel() -> some View { modifier(FrostedPanel()) }
}
