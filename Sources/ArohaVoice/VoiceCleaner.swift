import Accelerate
import CRNNoise

/// Takes the noise of the room and the keyboard out of a voice. Apple's voice processing leaves much of it, and its
/// automatic gain makes what it leaves louder; with headphones there is no voice processing at all. Audio thread only.
final class VoiceCleaner {
    static let rate = 48000.0
    private static let frame = Int(rnnoise_get_frame_size())
    /// RNNoise takes loud hiss for a voice and lets it through. 18 dB quieter it does not, and quiet voices still pass.
    private static let down: Float = 1 / 8
    private let state = rnnoise_create(nil)

    deinit { rnnoise_destroy(state) }

    /// Samples in the range of 16-bit integers, in whole 10 ms. The voice comes out 10 ms later.
    func clean(_ samples: UnsafeMutablePointer<Float>, count: Int) {
        guard count.isMultiple(of: Self.frame) else { return }
        var down = Self.down, up = 1 / Self.down
        vDSP_vsmul(samples, 1, &down, samples, 1, vDSP_Length(count))
        for start in stride(from: 0, to: count, by: Self.frame) {
            _ = rnnoise_process_frame(state, samples + start, samples + start)
        }
        vDSP_vsmul(samples, 1, &up, samples, 1, vDSP_Length(count))
    }
}
