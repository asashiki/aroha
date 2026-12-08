import Foundation

/// What the screen should be set up for while a video plays, derived from mpv's `video-params` once a file's first
/// frame is up and handed to the `VideoSurface` (EDR on the display layer for HDR).
struct DisplayFormat: Equatable, Sendable {
    var width: Int
    var height: Int
    var fps: Double?
    /// `video-params/sig-peak`: the video's peak over SDR white.
    var sigPeak: Double?
    var gamma: String?
    var primaries: String?

    /// PQ / HLG transfer or a peak above SDR white.
    var isHDR: Bool {
        if let gamma, ["pq", "hlg"].contains(gamma) { return true }
        return (sigPeak ?? 0) > 1
    }
    /// The video shows above SDR white where the display allows it (EDR).
    var extendsDynamicRange: Bool { isHDR }

    /// Parses mpv's `video-params` JSON.
    init?(videoParams json: String?, fps: Double?) {
        guard let json, let data = json.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let w = (dict["dw"] as? NSNumber ?? dict["w"] as? NSNumber)?.intValue ?? 0
        let h = (dict["dh"] as? NSNumber ?? dict["h"] as? NSNumber)?.intValue ?? 0
        guard w > 0, h > 0 else { return nil }
        width = w; height = h
        self.fps = fps
        sigPeak = (dict["sig-peak"] as? NSNumber)?.doubleValue
        gamma = dict["gamma"] as? String
        primaries = dict["primaries"] as? String
    }
}

/// The screen as the playback info shows it.
struct DisplayOutput: Equatable, Sendable {
    var width: Int?
    var height: Int?
    var refreshRate: Double?
}
