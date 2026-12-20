import Foundation
import ArohaCore

/// The look of text subtitles, persisted in `SettingKey.subtitle*` and applied as mpv `sub-*` properties. ASS subtitles
/// keep their own styling (mpv's `sub-ass-override` default) except for scale and position.
public struct SubtitleStyle: Sendable, Equatable {
    public static let defaultLanguages = "chi,zho,zh,chs,sc"
    /// mpv measures text margins relative to a 720-unit canvas. Leave room for outlines at 100%.
    public static let marginY = 10
    /// `sub-scale` (1 = mpv's default size).
    public var scale: Double = 1
    /// `sub-pos`: 0 = top, 100 = bottom (default), up to 150.
    public var position: Double = 100
    /// Font family; empty = the bundled Go Noto Current.
    public var font: String = ""
    /// `#RRGGBB` or `#AARRGGBB`.
    public var color: String = "#FFFFFF"
    /// `sub-outline-size` (mpv's default 3; replaces deprecated `sub-border-size`).
    public var borderSize: Double = 3

    public init() {}

    public static func load() -> SubtitleStyle {
        var s = SubtitleStyle()
        s.scale = Settings.double(.subtitleScale, default: 1)
        s.position = Settings.double(.subtitlePosition, default: 100)
        s.font = Settings.string(.subtitleFont, default: "")
        s.color = Settings.string(.subtitleColor, default: "#FFFFFF")
        s.borderSize = Settings.double(.subtitleBorder, default: 3)
        return s
    }

    public func save() {
        Settings.set(.subtitleScale, scale)
        Settings.set(.subtitlePosition, position)
        Settings.set(.subtitleFont, font)
        Settings.set(.subtitleColor, color)
        Settings.set(.subtitleBorder, borderSize)
    }

    var mpvProperties: [(String, String)] {
        [
            ("sub-scale", String(format: "%.2f", scale)),
            ("sub-pos", String(Int(position.rounded()))),
            ("sub-use-margins", "yes"),
            ("sub-margin-y", String(Self.marginY)),
            ("sub-font", font.isEmpty ? (SubtitleFonts.directory != nil ? SubtitleFonts.bundledFamily : "") : font),
            ("sub-color", color),
            ("sub-outline-size", String(format: "%.1f", borderSize)),
        ]
    }
}
