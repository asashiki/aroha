import SwiftUI

/// "Translucent Obsidian & Warm Amber" — 深夜独立放映室.
enum Theme {
    static let obsidian = Color(red: 0.055, green: 0.047, blue: 0.043)      // #0E0C0B
    static let obsidian2 = Color(red: 0.082, green: 0.071, blue: 0.059)     // #15120F
    static let card = Color(red: 0.114, green: 0.098, blue: 0.082)          // #1D1915 raised
    static let amberInk = Color(red: 0.10, green: 0.07, blue: 0.035)        // #1A1209 text on amber
    static let amber = Color(red: 0.91, green: 0.66, blue: 0.29)            // #E8A84A
    static let text = Color(red: 0.949, green: 0.918, blue: 0.875)          // #F2EADF
    static let dim = text.opacity(0.62)
    static let faint = text.opacity(0.38)
    static let hairline = text.opacity(0.08)
    static let hairlineStrong = text.opacity(0.14)
    static let ok = Color(red: 0.616, green: 0.745, blue: 0.541)            // #9DBE8A
    // layout (artboard aroha-ui-v1, 4 pt grid)
    static let pagePad: CGFloat = 56, sectionGap: CGFloat = 48, cardGap: CGFloat = 24
    static let warn = Color(red: 0.95, green: 0.70, blue: 0.35)
    static let bad = Color(red: 0.95, green: 0.45, blue: 0.40)

    static func mono(_ size: CGFloat, _ w: Font.Weight = .regular) -> Font {
        .system(size: size, weight: w, design: .default).monospacedDigit()
    }
}

/// Drop-in replacement for `@State`: with Command Line Tools only (no Xcode) the SwiftUI macro plugin
/// that backs `@State` on the macOS 27 SDK is missing, so view-local state is kept in a StateObject box.
final class LocalBox<T>: ObservableObject { @Published var value: T; init(_ v: T) { value = v } }

@propertyWrapper struct Local<T>: DynamicProperty {
    @StateObject private var box: LocalBox<T>
    init(wrappedValue: T) { _box = StateObject(wrappedValue: LocalBox(wrappedValue)) }
    var wrappedValue: T { get { box.value } nonmutating set { box.value = newValue } }
    var projectedValue: Binding<T> { Binding(get: { box.value }, set: { box.value = $0 }) }
}
