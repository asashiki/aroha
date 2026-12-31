#if os(iOS)
import Nuke
import SwiftUI
import Vision

/// What a page takes from the picture at its top: a dark colour to go on with below it, and which part of a wide picture
/// to keep where only a tall piece of it is shown.
public struct ArtworkLook: Sendable, Equatable {
    /// Red, green and blue, 0...1.
    public var tint: SIMD3<Double>
    /// 0: the left edge, 1: the right one.
    public var focus: Double

    /// Until the picture is known.
    public static let plain = ArtworkLook(tint: SIMD3(0.06, 0.06, 0.07), focus: 0.5)

    public static func color(_ tint: SIMD3<Double>) -> Color { Color(.sRGB, red: tint.x, green: tint.y, blue: tint.z) }

    @MainActor private static var known: [URL: ArtworkLook] = [:]
    /// Vision blocks its thread and waits for others. Several at once on the threads of Swift's tasks leave none for either.
    private static let queue = DispatchQueue(label: "win.aroha.artwork-look", qos: .utility)

    /// `url`: a small version of the picture is enough. nil: it can't be loaded.
    @MainActor public static func of(_ url: URL) async -> ArtworkLook? {
        if let look = known[url] { return look }
        guard let picture = try? await ImagePipeline.shared.image(for: url).cgImage else { return nil }
        let look = await withCheckedContinuation { done in
            queue.async { done.resume(returning: ArtworkLook(tint: tint(of: picture), focus: focus(in: picture))) }
        }
        known[url] = look
        return look
    }

    /// The hue that the colourful parts share, dark enough for white text.
    private static func tint(of picture: CGImage) -> SIMD3<Double> {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard isDrawn else { return plain.tint }
        var sum = SIMD3<Double>.zero, weights = 0.0
        for start in stride(from: 0, to: pixels.count, by: 4) {
            let color = SIMD3(Double(pixels[start]), Double(pixels[start + 1]), Double(pixels[start + 2])) / 255
            let weight = 0.02 + (color.max() - color.min())
            sum += color * weight
            weights += weight
        }
        let mean = sum / weights
        let high = mean.max(), low = mean.min()
        guard high > 0.01 else { return plain.tint }
        let saturation = (high - low) / high
        // As strong as the picture is colourful, within what still looks like a dark page.
        let wanted = min(max(saturation * 1.5, 0.12), 0.72), brightness = 0.21 + 0.1 * wanted
        let pure = high - low > 0.001 ? (mean - low) / (high - low) : SIMD3(repeating: 1)
        return brightness * (SIMD3(repeating: 1 - wanted) + pure * wanted)
    }

    private static func focus(in picture: CGImage) -> Double {
        let request = VNGenerateAttentionBasedSaliencyImageRequest()
        guard (try? VNImageRequestHandler(cgImage: picture).perform([request])) != nil,
              let box = request.results?.first?.salientObjects?.max(by: { $0.confidence < $1.confidence })?.boundingBox else { return 0.5 }
        return min(max(box.midX, 0.15), 0.85)
    }
}

/// A picture that fills its place, keeping what `focus` says when it is wider than that.
public struct FocusedArtwork: View {
    let url: URL?
    let focus: Double
    let tallest: Double?

    /// `tallest`: how high it may grow. The picture is loaded once for that, or it would be gone for a moment with every
    /// new height.
    public init(_ url: URL?, focus: Double, tallest: Double? = nil) { self.url = url; self.focus = focus; self.tallest = tallest }

    public var body: some View {
        GeometryReader { space in
            let size = space.size, width = max(size.width, size.height * 16 / 9)
            // The focus comes to the middle, as far as the picture reaches.
            let start = min(max(width * focus - size.width / 2, 0), width - size.width)
            let loaded = tallest.map { CGSize(width: max(size.width, $0 * 16 / 9), height: $0) } ?? CGSize(width: width, height: size.height)
            ArtworkImage(url, size: loaded)
                .frame(width: width, height: size.height)
                .offset(x: -start)
        }
        .clipped()
    }
}
#endif
