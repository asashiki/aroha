import Foundation
import ArohaCore

// Public contract of the player. The engine (MpvEngine), the video surface and the playback-session reporting live
// behind `PlayerModel`; the UI and plugins only use what is declared here.

public struct Track: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable { case video, audio, subtitle }
    /// mpv track id (`aid` / `sid` / `vid`).
    public var id: Int
    public var kind: Kind
    public var title: String?
    public var language: String?
    public var codec: String?
    public var isExternal: Bool
    public var isSelected: Bool
    public var isDefault: Bool
    /// Of an external track: the path or address mpv has it from. It may carry a token.
    var file: String?
    /// Its place among the streams of the file it is in, as FFmpeg counts them.
    var stream: Int?
    public init(id: Int, kind: Kind, title: String?, language: String?, codec: String?, isExternal: Bool, isSelected: Bool, isDefault: Bool) {
        self.id = id; self.kind = kind; self.title = title; self.language = language; self.codec = codec
        self.isExternal = isExternal; self.isSelected = isSelected; self.isDefault = isDefault
    }
    /// The track's own name, its language and its format, as far as they are known.
    public var displayTitle: String {
        let format = codec.flatMap { $0.isEmpty ? nil : Self.formatName($0) }, spoken = language.flatMap(Self.languageName)
        var name = title.flatMap { $0.isEmpty ? nil : $0 }
        // A server's subtitle without a name comes named after its codes, like "chi · SUBRIP".
        if let given = name, let last = given.components(separatedBy: " · ").last,
           given == language || (given == [language, last].compactMap(\.self).joined(separator: " · ") && Self.formatName(last) == format) { name = nil }
        var parts = [name ?? spoken ?? (kind == .audio ? "音轨 \(id)" : kind == .subtitle ? "字幕 \(id)" : "#\(id)")]
        if let name, let spoken, !name.contains(spoken) { parts.append(spoken) }
        if let format { parts.append(format) }
        return parts.joined(separator: " · ")
    }

    private static let names = Locale(identifier: "zh-Hans")
    private static func languageName(_ code: String) -> String? {
        switch code.lowercased() {
        case "", "und", "unknown", "mis", "mul", "zxx": nil
        case "chs": "简体中文"
        case "cht": "繁体中文"
        default: names.localizedString(forIdentifier: code) ?? code
        }
    }
    private static func formatName(_ codec: String) -> String {
        let codec = codec.lowercased()
        return switch codec {
        case "subrip": "SRT"
        case "hdmv_pgs_subtitle", "pgssub": "PGS"
        case "dvd_subtitle": "VobSub"
        case "dvb_subtitle": "DVB"
        case "webvtt": "VTT"
        case "mov_text": "MP4"
        case "truehd": "TrueHD"
        default: codec.hasPrefix("pcm_") ? "PCM" : codec.uppercased()
        }
    }
}

/// Facts about the open file that plugins (quality, danmaku …) pick configurations by.
public struct VideoInfo: Sendable, Hashable {
    public var width: Int = 0
    public var height: Int = 0
    public var fps: Double = 0
    public var codec: String?
    public var isHDR: Bool = false
    public var pixelFormat: String?
    public var hwdec: String?
    public init() {}
}

public struct PlaybackStats: Sendable, Hashable {
    public var droppedFrames: Int = 0
    public var decoderDroppedFrames: Int = 0
    public var displayFPS: Double = 0
    public var estimatedVFFPS: Double = 0
    public var avsync: Double = 0
    public var cacheSeconds: Double = 0
    public var bitrate: Double = 0
    public init() {}
}

/// What to play. Built from a server `PlaybackSource` or a local file.
public struct PlaybackRequest: Sendable, Hashable {
    public var url: URL
    /// No secrets: they follow every redirect.
    public var headers: [String: String] = [:]
    /// For the server in `url` alone.
    public var login: StreamLogin?
    public var title: String
    public var subtitle: String?
    public var startPosition: Double = 0
    /// External subtitle files to add (`sub-add`).
    public var externalSubtitles: [ExternalTrack] = []
    public var chapters: [Chapter] = []
    public var markers: [Marker] = []
    /// The server item + source, nil for local files.
    public var source: PlaybackSource?
    public init(url: URL, title: String) { self.url = url; self.title = title }

    public var item: MediaItem? { source?.item }
}

/// A subtitle/audio file injected into the player (by the server or a plugin's track provider).
public struct ExternalTrack: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable { case audio, subtitle }
    public var id: String { url.absoluteString }
    public var kind: Kind
    public var url: URL
    public var title: String
    public var language: String?
    public var select: Bool
    public init(kind: Kind, url: URL, title: String, language: String? = nil, select: Bool = false) {
        self.kind = kind; self.url = url; self.title = title; self.language = language; self.select = select
    }
}

/// Lifecycle events delivered to plugins' `playbackHooks` and the session reporter. Always on the main actor.
public enum PlaybackEvent: Sendable {
    /// A file is about to load: last chance to set options (shaders, vf) — see `PlayerModel.setOption`.
    case willLoad(PlaybackRequest)
    /// First frame shown / format known.
    case started(PlaybackRequest, VideoInfo)
    case paused(Bool)
    case seeked(Double)
    case speedChanged(Double)
    /// Once per second while playing.
    case tick(position: Double, duration: Double)
    /// Watched: normal playback past 90% of the duration for a few seconds, or credits that were played into and then
    /// skipped. Seeking to either place doesn't count, nor does reaching the end that way. Once per playback; playing
    /// again from the end can send it again.
    case nearlyFinished(PlaybackRequest)
    /// File ended or the user stopped. `completed` = reached the end.
    case ended(PlaybackRequest, position: Double, completed: Bool)
}

public enum PlayerPhase: Sendable, Equatable {
    case idle, loading, playing, paused, buffering, ended
    case failed(String)
}

/// Video aspect / zoom presentation mode applied to the display layer.
public enum VideoZoomMode: String, CaseIterable, Sendable, Identifiable {
    case fit
    case fill
    case aspect16x9
    case aspect4x3

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .fit: "适应画面"
        case .fill: "铺满画面"
        case .aspect16x9: "16:9"
        case .aspect4x3: "4:3"
        }
    }
}
