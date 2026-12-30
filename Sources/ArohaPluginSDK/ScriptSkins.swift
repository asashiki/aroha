import Foundation
@preconcurrency import JavaScriptCore
import SwiftUI
import ArohaDesign

/// What a script writes to `aroha.skins.add`. Four colours for each appearance are enough, the others follow from them.
struct SkinSpec: Decodable {
    struct Side: Decodable {
        var background: String, surface: String, text: String, accent: String
        var sidebar: String?, surfaceLow: String?, surfaceHover: String?, surfaceHigh: String?, surfaceHighest: String?
        var secondaryText: String?, tertiaryText: String?, onText: String?, onAccent: String?
    }

    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    var id: String
    var name: String
    var light: Side
    var dark: Side
    var panel: String?
    var roundness: Double?
    var image: String?
    var imageOpacity: Double?

    /// A skin nobody could read is refused, and the author is told which colour it is.
    func skin(id: String) throws -> Skin {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...12).contains(name.count), name.unicodeScalars.count <= 48 else { throw Problem("name 应为 1 到 12 个字") }
        let light = try Palette(light, "light"), dark = try Palette(dark, "dark")
        let panel = try panel.map { try RGB($0, "panel") } ?? RGB(0x111115)
        try Palette.check("panel 上的白字", RGB(0xF5F5F7), panel, 7)
        func tone(_ part: KeyPath<Palette, RGB>) -> Skin.Tone { Skin.Tone(light[keyPath: part].value, dark[keyPath: part].value) }
        var skin = Skin(
            id: id, name: name, background: tone(\.background), sidebar: tone(\.sidebar), surfaceLow: tone(\.surfaceLow), surface: tone(\.surface),
            surfaceHover: tone(\.surfaceHover), surfaceHigh: tone(\.surfaceHigh), surfaceHighest: tone(\.surfaceHighest), text: tone(\.text),
            secondaryText: tone(\.secondaryText), tertiaryText: tone(\.tertiaryText), onText: tone(\.onText), accent: tone(\.accent),
            onAccent: tone(\.onAccent), panel: Color(rgb: panel.value), roundness: min(max(roundness ?? 1, 0), 2))
        // More than this and the words on it are lost.
        skin.pictureOpacity = min(max(imageOpacity ?? 0.2, 0.05), 0.4)
        return skin
    }

    struct RGB: Equatable {
        let value: UInt32
        init(_ value: UInt32) { self.value = value }
        init(_ text: String, _ name: String) throws {
            guard text.utf8.count == 7, text.hasPrefix("#"), text.utf8.dropFirst().allSatisfy({ Character(UnicodeScalar($0)).isHexDigit }),
                  let value = UInt32(text.dropFirst(), radix: 16) else { throw Problem("\(name) 应写成 #RRGGBB") }
            self.value = value
        }

        private var parts: [Double] { [16, 8, 0].map { Double((value >> $0) & 0xFF) } }

        /// `share` of the way to the other colour.
        func toward(_ other: RGB, _ share: Double) -> RGB {
            RGB(zip(parts, other.parts).reduce(0) { $0 << 8 | UInt32(($1.0 + ($1.1 - $1.0) * share).rounded()) })
        }

        /// As WCAG counts it, 1 to 21.
        func contrast(_ other: RGB) -> Double {
            func light(_ color: RGB) -> Double {
                zip(color.parts, [0.2126, 0.7152, 0.0722]).reduce(0) { sum, part in
                    let v = part.0 / 255
                    return sum + part.1 * (v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4))
                }
            }
            let a = light(self), b = light(other)
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
    }

    private struct Palette {
        let background, sidebar, surfaceLow, surface, surfaceHover, surfaceHigh, surfaceHighest: RGB
        let text, secondaryText, tertiaryText, onText, accent, onAccent: RGB

        init(_ side: Side, _ name: String) throws {
            func given(_ text: String?, _ part: String) throws -> RGB? { try text.map { try RGB($0, "\(name).\(part)") } }
            let background = try RGB(side.background, "\(name).background"), surface = try RGB(side.surface, "\(name).surface")
            let text = try RGB(side.text, "\(name).text"), accent = try RGB(side.accent, "\(name).accent")
            self.background = background
            self.surface = surface
            self.text = text
            self.accent = accent
            sidebar = try given(side.sidebar, "sidebar") ?? background.toward(text, 0.04)
            surfaceLow = try given(side.surfaceLow, "surfaceLow") ?? background.toward(text, 0.02)
            surfaceHover = try given(side.surfaceHover, "surfaceHover") ?? surface.toward(text, 0.05)
            surfaceHigh = try given(side.surfaceHigh, "surfaceHigh") ?? surface.toward(text, 0.09)
            surfaceHighest = try given(side.surfaceHighest, "surfaceHighest") ?? surface.toward(text, 0.16)
            secondaryText = try given(side.secondaryText, "secondaryText") ?? text.toward(background, 0.22)
            tertiaryText = try given(side.tertiaryText, "tertiaryText") ?? text.toward(background, 0.38)
            onText = try given(side.onText, "onText") ?? background
            let white = RGB(0xFFFFFF), black = RGB(0x111114)
            onAccent = try given(side.onAccent, "onAccent") ?? (accent.contrast(white) >= accent.contrast(black) ? white : black)

            for (place, back) in [("background", background), ("surface", surface), ("sidebar", sidebar)] {
                try Self.check("\(name).text 在 \(place) 上", text, back, 4.5)
                try Self.check("\(name).secondaryText 在 \(place) 上", secondaryText, back, 4)
                try Self.check("\(name).tertiaryText 在 \(place) 上", tertiaryText, back, 3)
                try Self.check("\(name).accent 在 \(place) 上", accent, back, 3)
            }
            try Self.check("\(name).onAccent 在 accent 上", onAccent, accent, 4)
            try Self.check("\(name).onText 在 text 上", onText, text, 4.5)
        }

        static func check(_ what: String, _ one: RGB, _ other: RGB, _ least: Double) throws {
            let found = one.contrast(other)
            guard found < least else { return }
            throw Problem("\(what)看不清：对比度 \(String(format: "%.1f", found))，至少要 \(String(format: "%g", least))")
        }
    }
}

extension ScriptPlugin {
    static let maxSkins = 8

    func installSkins(_ def: (String, Any) -> Void) {
        let add: @convention(block) (JSValue) -> Void = { [weak self] spec in
            MainActor.assumeIsolated { self?.addSkin(Self.text(spec) ?? "") }
        }
        def("skinAdd", add)
    }

    private func addSkin(_ json: String) {
        guard manifest.requires?.contains("skins") == true else { return refuse("skins.add: \"skins\" is missing in requires") }
        guard isStarting, let context else { return refuse("skins.add: only while the script starts") }
        do {
            let spec = try JSONDecoder().decode(SkinSpec.self, from: Data(json.utf8))
            let id = "\(manifest.id).\(spec.id)", known = ThemeState.shared.skins
            guard HostAccess.isPageId(spec.id), !known.contains(where: { $0.id == id }),
                  known.count(where: { $0.id.hasPrefix(manifest.id + ".") }) < Self.maxSkins else {
                return refuse("skins.add: needs its own id like \"mint\", at most \(Self.maxSkins) skins")
            }
            var skin = try spec.skin(id: id)
            if let image = spec.image {
                guard let url = URL(string: image), HostPolicy(manifest).match(url) == .site else {
                    return refuse("skins.add：image 要是 hosts 里网站的 https 地址")
                }
                // Fetched when the skin is chosen, not before.
                skin.picture = { [weak self] in await self?.artwork.load(.site(url), width: 1080) }
            }
            context.add(skin)
        } catch let problem as SkinSpec.Problem {
            refuse("skins.add：\(problem.localizedDescription)")
        } catch {
            refuse("skins.add：要有 id、name、light 和 dark，两边都要写 background、surface、text、accent")
        }
    }
}
