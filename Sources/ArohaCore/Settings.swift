import Foundation

/// Typed keys for app-wide settings (UserDefaults). Plugins keep their own settings in `PluginSettings`, never here.
public enum SettingKey: String, CaseIterable, Sendable {
    // General
    case startPage = "general.startPage"               // "home" | "library:<id>"
    case language = "general.language"
    case skipSignIn = "general.skipSignIn"             // Bool: 「先不登录，直接进入」 was chosen
    // Appearance
    case appearanceMode = "appearance.mode"            // "system" | "light" | "dark"
    case themeAccent = "appearance.accent"             // "monochrome" | "azure" | "amber"
    case posterDensity = "appearance.posterDensity"     // "compact" | "regular" | "large"
    case artworkQuality = "artwork.quality"             // "standard" | "high" | "original"
    case artworkCacheMB = "artwork.cacheMB"             // Int MB, default 1024
    case showWatchedBadges = "appearance.watchedBadges"
    // Libraries & Home
    case hiddenLibraries = "libraries.hidden"
    case libraryOrder = "libraries.order"
    case homeHiddenSections = "home.hiddenSections"
    // Playback
    case hardwareDecoding = "playback.hwdec"           // Bool
    case autoSkipIntro = "playback.autoSkipIntro"       // Bool
    case autoSkipCredits = "playback.autoSkipCredits"   // Bool
    case autoPlayNext = "playback.autoPlayNext"         // Bool
    case resumeBehaviour = "playback.resume"            // "ask" | "resume" | "start"
    case defaultAudioLanguage = "playback.audioLang"
    case defaultSubtitleLanguage = "playback.subLang"
    case seekShort = "playback.seekShort"               // seconds, Double
    case seekLong = "playback.seekLong"
    case audioDelay = "playback.audioDelay"
    case matchRefreshRate = "playback.matchRefreshRate"
    case mpvConf = "playback.mpvConf"                   // user's extra mpv.conf text
    // Subtitles
    case subtitleScale = "subtitle.scale"
    case subtitlePosition = "subtitle.position"
    case subtitleFont = "subtitle.font"
    case subtitleColor = "subtitle.color"
    case subtitleBorder = "subtitle.border"
    // Screenshots
    case screenshotShortcut = "screenshot.shortcut"
    case screenshotIncludeSubtitles = "screenshot.subtitles"          // Bool, default false
    case screenshotIncludeDanmaku = "screenshot.includeDanmaku"       // Bool, default false
    case screenshotWatermark = "screenshot.watermark"
    case screenshotFolder = "screenshot.folder"
}

public enum Settings {
    public static var defaults: UserDefaults { .standard }

    public static func bool(_ key: SettingKey, default value: Bool) -> Bool {
        defaults.object(forKey: key.rawValue) as? Bool ?? value
    }
    public static func int(_ key: SettingKey, default value: Int) -> Int {
        if let v = defaults.object(forKey: key.rawValue) as? Int { return v }
        if let v = defaults.object(forKey: key.rawValue) as? Double { return Int(v) }
        return value
    }
    public static func double(_ key: SettingKey, default value: Double) -> Double {
        if let v = defaults.object(forKey: key.rawValue) as? Double { return v }
        if let v = defaults.object(forKey: key.rawValue) as? Int { return Double(v) }
        return value
    }
    public static func string(_ key: SettingKey, default value: String) -> String {
        defaults.string(forKey: key.rawValue) ?? value
    }
    public static func set(_ key: SettingKey, _ value: Any?) { defaults.set(value, forKey: key.rawValue) }
}
