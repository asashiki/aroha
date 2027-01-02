import Foundation

/// Typed keys for app-wide settings (UserDefaults). Plugins keep their own settings in `PluginSettings`, never here.
public enum SettingKey: String, CaseIterable, Sendable {
    // General
    case startPage = "general.startPage"               // "home" | "library:<id>"
    case language = "general.language"
    case sidebarOrder = "general.sidebarOrder"         // JSON string list: 首页…模块 as dragged
    case skipSignIn = "general.skipSignIn"             // Bool: 「跳过」 was chosen on the welcome page
    // Appearance
    case appearanceMode = "appearance.mode"            // "system" | "light" | "dark"
    case skin = "appearance.skin"                       // id of a skin, see `ThemeState`
    case themeAccent = "appearance.accent"             // Written by versions before 2.4 at every launch, see `ModuleDefaults`
    case posterDensity = "appearance.posterDensity"     // "compact" | "regular" | "large"
    case artworkQuality = "artwork.quality"             // "standard" | "high" | "original"
    case artworkCacheMB = "artwork.cacheMB"             // Int MB, default 1024
    case showWatchedBadges = "appearance.watchedBadges"
    // Libraries & Home
    case hiddenLibraries = "libraries.hidden"
    case libraryOrder = "libraries.order"
    case homeHiddenSections = "home.hiddenSections"
    case homeSectionOrder = "home.sectionOrder"         // string list, on the phone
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
    case playerPinnedModules = "player.pinnedModules"   // JSON string list: ids of the buttons on the control bar
    case playerModulesFloat = "player.modulesFloat"     // Bool
    case playerModulesPosition = "player.modulesPosition" // JSON string list: x, y of the floating bar, 0...1
    case screenshotIncludeSubtitles = "screenshot.subtitles"          // Bool, default false
    case screenshotIncludeDanmaku = "screenshot.includeDanmaku"       // Bool, default false
    case screenshotWatermark = "screenshot.watermark"
    case screenshotFolder = "screenshot.folder"
    // AI service (the keys are in `Credentials`)
    case aiAddress = "ai.address"
    case aiChatModel = "ai.chatModel"
    case aiSpeechModel = "ai.speechModel"
    case aiSeparateSpeech = "ai.separateSpeech"         // Bool: false in what 2.3.0 stored when both services were one
    case aiSpeechAddress = "ai.speechAddress"
    case aiLocalText = "ai.localText"                   // Bool: translated by macOS
    case aiLocalSpeech = "ai.localSpeech"               // Bool: recognised on this Mac
    case aiDecisionAddress = "ai.decisionAddress"
    case aiDecisionModel = "ai.decisionModel"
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
