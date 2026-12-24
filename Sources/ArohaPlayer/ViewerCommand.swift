import Foundation
import ArohaCore

/// What a low-level player command means to everyone in a room.
enum ViewerCommand: Equatable {
    /// nil = the other way round.
    case pause(Bool?)
    case seek(Double), seekBy(Double)
    case speed(Double)
    /// Would tear this player off the common timeline.
    case refused

    private static let prefixes: Set<String> = [
        "osd-auto", "no-osd", "osd-bar", "osd-msg", "osd-msg-bar", "raw", "expand-properties", "repeatable", "nonrepeatable",
        "nonscalable", "async", "sync",
    ]

    /// nil: concerns only this player.
    init?(_ args: [String], speed: Double, position: Double, duration: Double) {
        var words = args.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        while let first = words.first, Self.prefixes.contains(first.replacingOccurrences(of: "_", with: "-")) { words.removeFirst() }
        guard let verb = words.first?.replacingOccurrences(of: "_", with: "-") else { return nil }
        if verb == "ab-loop" { self = .refused; return }
        guard words.count >= 2 else { return nil }
        let number = Double(words.count > 2 ? words[2] : "")
        if verb == "seek" {
            guard let amount = Double(words[1]), amount.isFinite else { return nil }
            let flags = words.dropFirst(2).flatMap { $0.split(separator: "+") }
            if flags.contains("absolute") {
                self = .seek(amount < 0 ? duration + amount : amount)
            } else if flags.contains("absolute-percent") {
                self = .seek(duration * amount / 100)
            } else {
                // Seeking by nothing only draws the picture again.
                guard amount != 0 else { return nil }
                self = .seekBy(flags.contains("relative-percent") ? duration * amount / 100 : amount)
            }
            return
        }
        guard ["set", "add", "cycle", "multiply"].contains(verb) else { return nil }
        switch words[1] {
        case "ab-loop-a", "ab-loop-b", "loop-file", "loop":
            self = .refused
        case "pause":
            self = .pause(verb == "set" ? words.count > 2 && !["no", "false", "0"].contains(words[2]) : nil)
        case "speed":
            switch verb {
            case "set": self = number.map(ViewerCommand.speed) ?? .refused
            case "multiply": self = number.map { .speed(speed * $0) } ?? .refused
            default: self = .speed(speed + (number ?? (words.count > 2 && words[2] == "down" ? -1 : 1)))
            }
        case "time-pos", "playback-time":
            guard let number, number.isFinite else { return nil }
            self = switch verb {
            case "set": .seek(number)
            case "multiply": .seek(position * number)
            default: .seekBy(number)
            }
        default:
            return nil
        }
    }
}

extension PlayerModel {
    /// The room, when what the viewer does here is for everyone in it. Who only sees an error leaves the others alone.
    var steering: WatchParty? { isFailed ? nil : room.flatMap { $0.steers ? $0.party : nil } }

    /// Passes a low-level command on to the room. False: there is none, or it concerns only this player.
    func roomTakes(_ args: [String]) -> Bool {
        guard steering != nil,
              let command = ViewerCommand(args, speed: speed, position: position, duration: duration) else { return false }
        switch command {
        case .pause(true?): pause()
        case .pause(false?): play()
        case .pause(.none): togglePause()
        case .seek(let target): seek(to: target)
        case .seekBy(let seconds): seek(by: seconds)
        case .speed(let value): setSpeed(value)
        case .refused: break
        }
        return true
    }

    /// Where a seek of the viewer goes. The labels show it at once, while the player may still be on its way elsewhere.
    func aim(at seconds: Double) -> Double? {
        guard session.started, !isFailed, seconds.isFinite else { return nil }
        let target = max(duration > 0 ? min(seconds, max(duration - 0.5, 0)) : seconds, 0)
        position = target
        return target
    }
}
