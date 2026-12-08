import Foundation
import Libmpv

/// A C string from libmpv as Swift text. mpv does not promise UTF-8 (log lines, error strings, track titles from
/// legacy files), so bytes that are not valid UTF-8 are read as Latin-1 instead of being dropped or trapping.
func mpvString(_ cString: UnsafePointer<CChar>) -> String {
    if let string = String(validatingCString: cString) { return string }
    let bytes = UnsafeBufferPointer(start: UnsafeRawPointer(cString).assumingMemoryBound(to: UInt8.self), count: strlen(cString))
    return String(String.UnicodeScalarView(bytes.map { Unicode.Scalar($0) }))
}

/// One property value mpv reported, copied out of libmpv's event memory (only valid until the next `mpv_wait_event`).
/// Node properties (track-list, chapter-list, video-params) are observed as strings: mpv's JSON of the node.
struct MpvValue: Sendable, Equatable {
    var double: Double?
    var int: Int64?
    var flag: Bool?
    var string: String?

    init(double: Double? = nil, int: Int64? = nil, flag: Bool? = nil, string: String? = nil) {
        self.double = double; self.int = int; self.flag = flag; self.string = string
    }

    init(_ property: mpv_event_property) {
        guard let data = property.data else { return }
        switch property.format {
        case MPV_FORMAT_DOUBLE:
            let value = data.assumingMemoryBound(to: Double.self).pointee
            double = value.isFinite ? value : nil
        case MPV_FORMAT_INT64:
            int = data.assumingMemoryBound(to: Int64.self).pointee
        case MPV_FORMAT_FLAG:
            flag = data.assumingMemoryBound(to: Int32.self).pointee != 0
        case MPV_FORMAT_STRING:
            string = data.assumingMemoryBound(to: UnsafePointer<CChar>?.self).pointee.map(mpvString)
        default:
            break
        }
    }

    var isEmpty: Bool { double == nil && int == nil && flag == nil && string == nil }

    /// The value as plugins see it (mpv's string form).
    var text: String? {
        if let string { return string }
        if let double { return String(double) }
        if let int { return String(int) }
        if let flag { return flag ? "yes" : "no" }
        return nil
    }
}
