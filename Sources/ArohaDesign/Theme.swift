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
    public static let background = Color(light: Color(rgb: 0xF5F5F7), dark: Color(rgb: 0x111113))
    public static let sidebar = Color(light: Color(rgb: 0xECECEF), dark: Color(rgb: 0x161618))
    public static let onBackground = Color(light: .black, dark: .white)
    public static let secondaryText = Color(light: Color(rgb: 0x1C1C1E, opacity: 0.84), dark: Color(rgb: 0xEBEBF5, opacity: 0.78))
    public static let tertiaryText = Color(light: Color(rgb: 0x3C3C43, opacity: 0.78), dark: Color(rgb: 0xEBEBF5, opacity: 0.6))
    public static let primary = Color(light: .black, dark: .white)
    public static let onPrimary = Color(light: .white, dark: .black)
    public static let outline = Color(light: Color(rgb: 0xD2D2D7), dark: Color(rgb: 0x38383A))
    public static let surfaceLow = Color(light: Color(rgb: 0xF7F7FA), dark: Color(rgb: 0x151517))
    public static let surface = Color(light: .white, dark: Color(rgb: 0x1C1C1E))
    public static let surfaceHigh = Color(light: Color(rgb: 0xE5E5EA), dark: Color(rgb: 0x2C2C2E))
    public static let surfaceHighest = Color(light: Color(rgb: 0xD1D1D6), dark: Color(rgb: 0x3A3A3C))
    public static let error = Color(light: Color(rgb: 0xFF3B30), dark: Color(rgb: 0xFF453A))
    /// Aroha's accent (warm amber).
    public static let accent = Color(rgb: 0xF2A23A)

    public static let cornerRadius: CGFloat = 8
    public static let cardCornerRadius: CGFloat = 6
}

/// Frosted dark panel used by player popovers and HUDs (v1 "unified dark frosted popovers").
public struct FrostedPanel: ViewModifier {
    public init() {}
    public func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.08)))
            .environment(\.colorScheme, .dark)
    }
}

public extension View {
    func frostedPanel() -> some View { modifier(FrostedPanel()) }
}
