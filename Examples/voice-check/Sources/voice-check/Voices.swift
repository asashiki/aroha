// The spoken files. `say -o` writes a file and makes no sound.
import AVFAudio
import Foundation

struct Voice: Sendable {
    var file: URL                                // raw 48 kHz mono floats, the loop with its silent gap
    var loop: [Float]
    var sentence: Sentence
    var period: Double { Double(loop.count) / sampleRate }
}

enum Voices {
    private static let cast = [
        ("A", "Samantha", "The quick brown fox jumps over the lazy dog while seven wizards brew strong coffee."),
        ("B", "Daniel", "My grandmother keeps a silver bicycle behind the old bakery on Thursday afternoons."),
        ("C", "Karen", "Please remember to water the tomatoes, feed both cats, and lock the garden gate."),
        ("D", "Moira", "Nobody expected the purple submarine to surface beside our tiny wooden fishing boat."),
    ]

    static func make(in folder: URL) throws -> [String: Voice] {
        var voices: [String: Voice] = [:]
        for (name, speaker, text) in cast {
            let spoken = folder.appendingPathComponent("\(name).aiff")
            let wave = folder.appendingPathComponent("\(name).wav")
            try run("/usr/bin/say", ["-v", speaker, "-o", spoken.path, text])
            try run("/usr/bin/afconvert", ["-f", "WAVE", "-d", "LEF32@48000", "-c", "1", spoken.path, wave.path])
            let loop = shape(try samples(of: wave))
            guard loop.count > Int(sampleRate * 2) else { throw CheckError("say -v \(speaker) produced no speech") }
            let file = folder.appendingPathComponent("\(name).f32")
            try RawAudio.write(loop, to: file)
            voices[name] = Voice(file: file, loop: loop, sentence: Sentence(loop: loop))
        }
        return voices
    }

    /// Trim the quiet ends, set the level (peaks stay under 0.45, so volume 2 does not clip), add 0.6 s of silence.
    private static func shape(_ samples: [Float]) -> [Float] {
        guard let first = samples.firstIndex(where: { abs($0) > 0.01 }),
              let last = samples.lastIndex(where: { abs($0) > 0.01 }) else { return [] }
        var speech = Array(samples[first ... last])
        let peak = speech.reduce(0) { max($0, abs($1)) }
        let gain = min(0.45 / peak, Float(pow(10, (-22 - decibels(speech)) / 20)))
        for index in speech.indices { speech[index] *= gain }
        speech.append(contentsOf: repeatElement(0, count: Int(sampleRate * 0.6)))
        return speech
    }

    private static func samples(of url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw CheckError("cannot read \(url.lastPathComponent)") }
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(buffer.frameLength)))
    }

    private static func run(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw CheckError("\(path) failed with status \(process.terminationStatus)")
        }
    }
}

struct CheckError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
