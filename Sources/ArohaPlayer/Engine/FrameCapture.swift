import AVFoundation
import CoreImage
import ImageIO
import QuartzCore
import UniformTypeIdentifiers

/// Both variants come from one presentation. Never seek or re-read the player for a preview edit.
public struct ScreenshotFrame: Sendable {
    public let video: CGImage
    public let subtitled: CGImage?
}

/// A screenshot taken from the display layer, for a hardware-decoded video: mpv's own screenshot can't read a
/// VideoToolbox frame held by vo_avfoundation ("Input image format videotoolbox not supported by libswscale"). Takes
/// the displayed frame at the video's display aspect and, with `includeSubtitles`, draws vo_avfoundation's subtitle
/// layer (another sample buffer layer beside the display layer) over it, as `screenshot subtitles` would.
@MainActor
enum FrameCapture {
    /// What is on the screen, not drawn yet.
    struct Shown: @unchecked Sendable {
        let video: CVPixelBuffer
        let subtitles: [(CVPixelBuffer, CGRect)]
        /// Of the display layer.
        let place: CGRect
        var width: Int { CVPixelBufferGetWidth(video) }
    }

    static func image(displayLayer layer: CALayer, includeSubtitles: Bool) -> CGImage? {
        guard let frame = capture(displayLayer: layer, collectSubtitles: includeSubtitles) else { return nil }
        return frame.subtitled ?? frame.video
    }

    static func capture(displayLayer layer: CALayer, collectSubtitles: Bool = true) -> ScreenshotFrame? {
        shown(displayLayer: layer, collectSubtitles: collectSubtitles).flatMap(draw)
    }

    static func captureAsync(displayLayer layer: CALayer, collectSubtitles: Bool = true) async -> ScreenshotFrame? {
        guard let shown = shown(displayLayer: layer, collectSubtitles: collectSubtitles) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            draw(shown)
        }.value
    }

    static func shown(displayLayer layer: CALayer, collectSubtitles: Bool = true) -> Shown? {
        guard #available(macOS 14.4, *),
              let displayLayer = layer as? AVSampleBufferDisplayLayer,
              let buffer = displayLayer.sampleBufferRenderer.displayedPixelBuffer()
        else { return nil }
        var subtitles: [(CVPixelBuffer, CGRect)] = []
        if collectSubtitles, let space = displayLayer.superlayer {
            for case let overlay as AVSampleBufferDisplayLayer in (space.sublayers ?? []) + (displayLayer.sublayers ?? []) {
                guard overlay !== displayLayer, !overlay.isHidden,
                      let bitmap = overlay.sampleBufferRenderer.displayedPixelBuffer() else { continue }
                subtitles.append((bitmap, overlay.convert(overlay.bounds, to: space)))
            }
        }
        return Shown(video: buffer, subtitles: subtitles, place: displayLayer.frame)
    }

    nonisolated static func draw(_ shown: Shown) -> ScreenshotFrame? {
        let buffer = shown.video, subtitles = shown.subtitles
        guard let frame = image(buffer) else { return nil }
        let size = displaySize(buffer)
        guard let drawing = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        drawing.draw(frame, in: CGRect(origin: .zero, size: size))
        guard let video = drawing.makeImage() else { return nil }
        let picture = AVMakeRect(aspectRatio: size, insideRect: shown.place)
        guard !subtitles.isEmpty, !picture.isEmpty else { return ScreenshotFrame(video: video, subtitled: nil) }
        let scale = CGSize(width: size.width / picture.width, height: size.height / picture.height)
        for (bitmap, rect) in subtitles {
            guard let overlay = image(bitmap) else { continue }
            // The exported frame has no window letterboxing. Fit captions in its bounds,
            // including captions the user deliberately put in a black bar.
            let destination = CGRect(x: (rect.minX - picture.minX) * scale.width,
                                     y: (rect.minY - picture.minY) * scale.height,
                                     width: rect.width * scale.width, height: rect.height * scale.height)
            drawing.draw(overlay, in: destination.intersection(CGRect(origin: .zero, size: size)))
        }
        return ScreenshotFrame(video: video, subtitled: drawing.makeImage())
    }

    private nonisolated static func image(_ buffer: CVPixelBuffer) -> CGImage? {
        // Tone-map HDR (PQ/HLG) frames to SDR before rasterizing to plain 8-bit sRGB so highlights do not clip;
        // Core Image treats `.toneMapHDRtoSDR` as a no-op for SDR buffers.
        let ciImage = CIImage(cvPixelBuffer: buffer, options: [.toneMapHDRtoSDR: true])
        return context.createCGImage(
            ciImage,
            from: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)),
            format: .RGBA8,
            colorSpace: sRGB
        )
    }

    /// Writes `image` to `file` (PNG or JPEG by its extension); whether it was written.
    nonisolated static func write(_ image: CGImage, to file: URL) -> Bool {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let type = file.pathExtension.lowercased() == "png" ? UTType.png : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }

    private nonisolated static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private nonisolated static let context = CIContext()

    /// The buffer's size at its pixel aspect ratio (an anamorphic video's wider than it is stored).
    private nonisolated static func displaySize(_ buffer: CVPixelBuffer) -> CGSize {
        let width = CGFloat(CVPixelBufferGetWidth(buffer))
        let height = CGFloat(CVPixelBufferGetHeight(buffer))
        guard let aspect = CVBufferCopyAttachment(buffer, kCVImageBufferPixelAspectRatioKey, nil) as? [CFString: Int],
              let across = aspect[kCVImageBufferPixelAspectRatioHorizontalSpacingKey],
              let down = aspect[kCVImageBufferPixelAspectRatioVerticalSpacingKey], across > 0, down > 0
        else { return CGSize(width: width, height: height) }
        return CGSize(width: (width * CGFloat(across) / CGFloat(down)).rounded(), height: height)
    }
}
