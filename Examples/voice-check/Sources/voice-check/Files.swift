// What the room and the person processes share: the line protocol, the host clock and the recorded sound on disk.
import Darwin
import Foundation

/// Room to person.
struct Command: Codable, Sendable {
    enum Kind: String, Codable { case joined, join, leave, roomLost, signal, mic, volume, stats, flush, quit }
    var c: Kind
    var seat: Int?
    var others: [Int]?
    var text: String?
    var on: Bool?
    var volume: Double?
}

/// Person to room.
struct Report: Codable, Sendable {
    enum Kind: String, Codable { case ready, signal, state, relay, stats, flushed }
    var e: Kind
    var seat: Int?
    var text: String?
    var people: [String: String]?
    var mic: String?
    var capturing: Bool?
    var values: [String: Double]?
}

enum HostClock {
    private static let scale: Double = {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return Double(base.numer) / Double(base.denom) / 1e9
    }()
    static func seconds(_ hostTime: UInt64) -> Double { Double(hostTime) * scale }
    static var now: Double { seconds(mach_absolute_time()) }
}

/// One call of a hook: when it happened, whose sound (0 where that means nothing) and the samples.
struct Chunk: Sendable {
    var time: Double
    var seat: Int
    var rate: Double
    var samples: [Float]
}

enum ChunkFile {
    private static let header = 24

    static func write(_ chunks: [Chunk], to url: URL) throws {
        var data = Data(capacity: chunks.reduce(0) { $0 + header + $1.samples.count * 4 })
        for chunk in chunks {
            for word in [chunk.time.bitPattern, chunk.rate.bitPattern,
                         UInt64(UInt32(truncatingIfNeeded: chunk.seat)) << 32 | UInt64(chunk.samples.count)] {
                withUnsafeBytes(of: word) { data.append(contentsOf: $0) }
            }
            chunk.samples.withUnsafeBytes { data.append(contentsOf: $0) }
        }
        try data.write(to: url)
    }

    static func read(_ url: URL) throws -> [Chunk] {
        let data = try Data(contentsOf: url)
        return data.withUnsafeBytes { bytes in
            var chunks: [Chunk] = []
            var offset = 0
            func word() -> UInt64 {
                defer { offset += 8 }
                return bytes.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
            }
            while offset + header <= bytes.count {
                let time = Double(bitPattern: word())
                let rate = Double(bitPattern: word())
                let tail = word()
                let count = Int(tail & 0xffff_ffff)
                guard offset + count * 4 <= bytes.count else { break }
                let samples = [Float](unsafeUninitializedCapacity: count) { buffer, filled in
                    UnsafeMutableRawBufferPointer(buffer).copyMemory(
                        from: UnsafeRawBufferPointer(rebasing: bytes[offset ..< offset + count * 4]))
                    filled = count
                }
                offset += count * 4
                chunks.append(Chunk(time: time, seat: Int(tail >> 32), rate: rate, samples: samples))
            }
            return chunks
        }
    }
}

enum RawAudio {
    static func write(_ samples: [Float], to url: URL) throws {
        try samples.withUnsafeBytes { Data($0) }.write(to: url)
    }
    static func read(_ url: URL) throws -> [Float] {
        try Data(contentsOf: url).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }
}
