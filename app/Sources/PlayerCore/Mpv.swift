import Foundation
import ArohaKit
import CMpv

/// Thin libmpv client-API wrapper.
///
/// Threading rule (important): with vo=gpu-next + macvk, mpv's VO thread does `DispatchQueue.main.sync`
/// for window work. Any blocking libmpv call made *on the main thread* can therefore deadlock.
/// Every call in this file must run off the main thread; `ArohaPlayer` funnels them through its queues.
final class Mpv {
    let h: OpaquePointer
    var onEvent: ((UnsafeMutablePointer<mpv_event>) -> Void)?
    private let eventQueue = DispatchQueue(label: "aroha.mpv.events", qos: .userInitiated)

    init?() {
        guard let h = mpv_create() else { return nil }
        self.h = h
    }

    @discardableResult func option(_ k: String, _ v: String) -> Int32 {
        let r = mpv_set_option_string(h, k, v)
        if r < 0 { Log.fmt("[aroha] mpv option %@=%@ failed: %@", k, v, String(cString: mpv_error_string(r))) }
        return r
    }

    func initialize() -> Bool {
        guard mpv_initialize(h) >= 0 else { return false }
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        mpv_set_wakeup_callback(h, { ctx in
            let me = Unmanaged<Mpv>.fromOpaque(ctx!).takeUnretainedValue()
            me.eventQueue.async { me.drain() }
        }, ctx)
        return true
    }

    private func drain() {
        while true {
            guard let ev = mpv_wait_event(h, 0) else { return }
            if ev.pointee.event_id == MPV_EVENT_NONE { return }
            onEvent?(ev)
            if ev.pointee.event_id == MPV_EVENT_SHUTDOWN { return }
        }
    }

    private func withArgs<T>(_ args: [String], _ body: (UnsafeMutablePointer<UnsafePointer<CChar>?>) -> T) -> T {
        let c = args.map { strdup($0) }
        defer { c.forEach { free($0) } }
        var p: [UnsafePointer<CChar>?] = c.map { UnsafePointer($0) } + [nil]
        return p.withUnsafeMutableBufferPointer { body($0.baseAddress!) }
    }

    @discardableResult func command(_ args: String...) -> Int32 { command(args) }
    @discardableResult func command(_ args: [String]) -> Int32 {
        let r = withArgs(args) { mpv_command(h, $0) }
        if r < 0 { Log.fmt("[aroha] mpv command %@ failed: %@", args.first ?? "", String(cString: mpv_error_string(r))) }
        return r
    }
    func commandAsync(_ args: [String]) { _ = withArgs(args) { mpv_command_async(h, 0, $0) } }

    func string(_ p: String) -> String? {
        guard let c = mpv_get_property_string(h, p) else { return nil }
        defer { mpv_free(c) }
        return String(cString: c)
    }
    func double(_ p: String) -> Double? {
        var v: Double = 0
        return mpv_get_property(h, p, MPV_FORMAT_DOUBLE, &v) >= 0 ? v : nil
    }
    func int(_ p: String) -> Int? {
        var v: Int64 = 0
        return mpv_get_property(h, p, MPV_FORMAT_INT64, &v) >= 0 ? Int(v) : nil
    }
    func flag(_ p: String) -> Bool? {
        var v: Int32 = 0
        return mpv_get_property(h, p, MPV_FORMAT_FLAG, &v) >= 0 ? v != 0 : nil
    }
    func json(_ p: String) -> Any? {
        // Node-valued properties (vo-passes, track-list…) are formatted as JSON by mpv_get_property_string.
        guard let s = string(p), let d = s.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: d)
    }
    @discardableResult func set(_ p: String, _ v: String) -> Int32 {
        let r = mpv_set_property_string(h, p, v)
        if r < 0 { Log.fmt("[aroha] mpv set %@ failed: %@", p, String(cString: mpv_error_string(r))) }
        return r
    }
    func observe(_ p: String, _ fmt: mpv_format, id: UInt64 = 0) { mpv_observe_property(h, id, p, fmt) }
    func requestLog(_ level: String) { mpv_request_log_messages(h, level) }

    func destroy() { mpv_terminate_destroy(h) }
}
