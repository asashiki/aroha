import AppKit
import SwiftUI
import Testing
@testable import ArohaCore
@testable import ArohaDesign

@MainActor @Suite struct SkinTests {
    /// Settings of nobody.
    private func withDefaults(_ work: (UserDefaults) -> Void) throws {
        let domain = "skin-test-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        work(defaults)
    }

    private func renamed(_ id: String) -> Skin {
        let one = Skin.monochrome
        return Skin(id: id, name: id, background: one.background, sidebar: one.sidebar, surfaceLow: one.surfaceLow, surface: one.surface,
                    surfaceHover: one.surfaceHover, surfaceHigh: one.surfaceHigh, surfaceHighest: one.surfaceHighest, text: one.text,
                    secondaryText: one.secondaryText, tertiaryText: one.tertiaryText, accent: one.accent, onAccent: one.onAccent, panel: one.panel)
    }

    @Test func theChoiceIsKept() throws {
        try withDefaults { defaults in
            let state = ThemeState(defaults: defaults)
            #expect(state.skin.id == "monochrome")
            state.add(renamed("test"), owner: "test.skins")
            state.choose("test")
            state.choose("nobody's")
            #expect(state.skin.id == "test" && defaults.string(forKey: SettingKey.skin.rawValue) == "test")
        }
    }

    /// 2.4.0 had two more of its own.
    @Test func aSkinThatIsGoneFallsBack() throws {
        try withDefaults { defaults in
            defaults.set("sakura", forKey: SettingKey.skin.rawValue)
            let state = ThemeState(defaults: defaults)
            #expect(state.skin.id == "monochrome" && state.skins.count == 1)
        }
    }

    @Test func aModulesSkinComesAndGoesWithIt() throws {
        try withDefaults { defaults in
            let state = ThemeState(defaults: defaults)
            // The app's own can't be replaced, nor taken away.
            #expect(!state.add(renamed("monochrome"), owner: "test.skins"))
            #expect(state.add(renamed("test"), owner: "test.skins"))
            state.choose("test")
            #expect(state.skin.id == "test")
            state.remove(owner: "test.skins")
            #expect(state.skin.id == "monochrome" && state.skins.count == 1)
            // At the next start the module comes after the settings are read.
            let next = ThemeState(defaults: defaults)
            #expect(next.skin.id == "monochrome")
            next.add(renamed("test"), owner: "test.skins")
            #expect(next.skin.id == "test")
        }
    }

    /// Of two opaque colours, as WCAG counts it.
    private func contrast(_ one: Color, _ other: Color) throws -> Double {
        func light(_ color: Color) throws -> Double {
            let c = try #require(NSColor(color).usingColorSpace(.sRGB))
            func linear(_ v: CGFloat) -> Double { v <= 0.04045 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
        }
        let a = try light(one), b = try light(other)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    @Test func textCanBeRead() throws {
        let skin = Skin.monochrome, id = skin.id
        for (name, side) in [("light", \Skin.Tone.light), ("dark", \Skin.Tone.dark)] {
            for (place, back) in [("background", skin.background), ("sidebar", skin.sidebar), ("surface", skin.surface)] {
                let back = back[keyPath: side]
                #expect(try contrast(skin.text[keyPath: side], back) >= 7, "\(id) \(name) text on \(place)")
                #expect(try contrast(skin.accent[keyPath: side], back) >= 4.5, "\(id) \(name) accent on \(place)")
                #expect(try contrast(skin.tertiaryText[keyPath: side], back) >= 4, "\(id) \(name) small text on \(place)")
            }
            #expect(try contrast(skin.onAccent[keyPath: side], skin.accent[keyPath: side]) >= 4.5, "\(id) \(name) on accent")
            #expect(try contrast(skin.onText[keyPath: side], skin.text[keyPath: side]) >= 7, "\(id) \(name) on text")
        }
        #expect(try contrast(Theme.Panel.text, skin.panel) >= 7, "\(id) panel")
    }
}
