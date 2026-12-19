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
    // Neutral Pro-App Surfaces (graphite dark / crisp paper light)
    public static let background = Color(light: Color(rgb: 0xF6F6F7), dark: Color(rgb: 0x0F0F12))
    public static let sidebar = Color(light: Color(rgb: 0xECECEE), dark: Color(rgb: 0x161619))
    public static let onBackground = Color(light: Color(rgb: 0x141417), dark: Color(rgb: 0xF5F5F7))
    public static let secondaryText = Color(light: Color(rgb: 0x52525B), dark: Color(rgb: 0xF5F5F7, opacity: 0.76))
    public static let tertiaryText = Color(light: Color(rgb: 0x71717A), dark: Color(rgb: 0x8E8E98))
    public static let primary = Color(light: Color(rgb: 0x141417), dark: Color(rgb: 0xF5F5F7))
    public static let onPrimary = Color(light: Color(rgb: 0xFFFFFF), dark: Color(rgb: 0x111114))
    public static let outline = Color(light: Color.black.opacity(0.09), dark: Color.white.opacity(0.08))
    public static let divider = Color(light: Color.black.opacity(0.07), dark: Color.white.opacity(0.07))
    public static let surfaceLow = Color(light: Color(rgb: 0xF1F1F3), dark: Color(rgb: 0x141418))
    public static let surface = Color(light: Color(rgb: 0xFFFFFF), dark: Color(rgb: 0x1C1C20))
    public static let surfaceHover = Color(light: Color(rgb: 0xEAEAEF), dark: Color(rgb: 0x242429))
    public static let surfaceHigh = Color(light: Color(rgb: 0xE3E3E8), dark: Color(rgb: 0x2A2A30))
    public static let surfaceHighest = Color(light: Color(rgb: 0xD5D5DC), dark: Color(rgb: 0x35353D))
    public static let error = Color(light: Color(rgb: 0xFF3B30), dark: Color(rgb: 0xFF453A))

    // Cached accent palettes
    private static let monoAccent = Color(light: Color(rgb: 0x18181B), dark: Color(rgb: 0xF5F5F7))
    private static let monoOnAccent = Color(light: Color(rgb: 0xFFFFFF), dark: Color(rgb: 0x111114))
    private static let monoAccentSoft = Color(light: Color.black.opacity(0.07), dark: Color.white.opacity(0.10))
    private static let monoAccentBorder = Color(light: Color.black.opacity(0.14), dark: Color.white.opacity(0.15))

    private static let azureAccent = Color(light: Color(rgb: 0x1D6FEB), dark: Color(rgb: 0x4B9BFF))
    private static let azureOnAccent = Color(light: Color(rgb: 0xFFFFFF), dark: Color(rgb: 0x0B1220))
    private static let azureAccentSoft = Color(light: Color(rgb: 0x1D6FEB, opacity: 0.12), dark: Color(rgb: 0x4B9BFF, opacity: 0.14))
    private static let azureAccentBorder = Color(light: Color(rgb: 0x1D6FEB, opacity: 0.28), dark: Color(rgb: 0x4B9BFF, opacity: 0.30))

    private static let amberAccent = Color(light: Color(rgb: 0xB86B11), dark: Color(rgb: 0xF5B942))
    private static let amberOnAccent = Color(light: Color(rgb: 0xFFFDF8), dark: Color(rgb: 0x121018))
    private static let amberAccentSoft = Color(light: Color(rgb: 0xB86B11, opacity: 0.12), dark: Color(rgb: 0xF5B942, opacity: 0.14))
    private static let amberAccentBorder = Color(light: Color(rgb: 0xB86B11, opacity: 0.28), dark: Color(rgb: 0xF5B942, opacity: 0.28))

    /// Dynamic accent driven by `ThemeState.shared.accent` (defaults to Monochrome).
    @MainActor public static var accent: Color {
        switch ThemeState.shared.accent {
        case .monochrome: monoAccent
        case .azure: azureAccent
        case .amber: amberAccent
        }
    }

    @MainActor public static var onAccent: Color {
        switch ThemeState.shared.accent {
        case .monochrome: monoOnAccent
        case .azure: azureOnAccent
        case .amber: amberOnAccent
        }
    }

    @MainActor public static var accentSoft: Color {
        switch ThemeState.shared.accent {
        case .monochrome: monoAccentSoft
        case .azure: azureAccentSoft
        case .amber: amberAccentSoft
        }
    }

    @MainActor public static var accentBorder: Color {
        switch ThemeState.shared.accent {
        case .monochrome: monoAccentBorder
        case .azure: azureAccentBorder
        case .amber: amberAccentBorder
        }
    }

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
            .background(Color(rgb: 0x111115, opacity: 0.70), in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.11), lineWidth: 1))
            .shadow(color: .black.opacity(0.32), radius: 18, y: 8)
            .environment(\.colorScheme, .dark)
    }
}

public extension View {
    func frostedPanel(cornerRadius: CGFloat = 16) -> some View {
        modifier(FrostedPanel(cornerRadius: cornerRadius))
    }
}
