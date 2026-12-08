import AVFoundation
import CoreImage
import ImageIO
import QuartzCore
import UniformTypeIdentifiers

/// A screenshot taken from the display layer, for a hardware-decoded video: mpv's own screenshot can't read a
/// VideoToolbox frame held by vo_avfoundation ("Input image format videotoolbox not supported by libswscale"). Takes
/// the displayed frame at the video's display aspect and, with `includeSubtitles`, draws vo_avfoundation's subtitle
/// layer (another sample buffer layer beside the display layer) over it, as `screenshot subtitles` would.
@MainActor
enum FrameCapture {
    static func image(displayLayer layer: CALayer, includeSubtitles: Bool) -> CGImage? {
        guard #available(macOS 14.4, *),
              let displayLayer = layer as? AVSampleBufferDisplayLayer,
              let buffer = displayLayer.sampleBufferRenderer.displayedPixelBuffer(), let frame = image(buffer)
        else { return nil }
        let size = displaySize(buffer)
        guard let drawing = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        drawing.draw(frame, in: CGRect(origin: .zero, size: size))
        if includeSubtitles, let space = displayLayer.superlayer {
            let picture = AVMakeRect(aspectRatio: size, insideRect: displayLayer.frame)
            let scale = CGSize(width: size.width / picture.width, height: size.height / picture.height)
            let subtitleLayers = ((space.sublayers ?? []) + (displayLayer.sublayers ?? []))
                .compactMap { $0 as? AVSampleBufferDisplayLayer }
                .filter { $0 !== displayLayer && !$0.isHidden }
            for subtitles in subtitleLayers {
                guard let overlay = subtitles.sampleBufferRenderer.displayedPixelBuffer().flatMap({ image($0) }) else { continue }
                let rect = subtitles.convert(subtitles.bounds, to: space)
                let x = (rect.minX - picture.minX) * scale.width
                let y = (rect.minY - picture.minY) * scale.height
                drawing.draw(overlay, in: CGRect(x: x, y: y, width: rect.width * scale.width, height: rect.height * scale.height))
            }
        }
        return drawing.makeImage()
    }

    private static func image(_ buffer: CVPixelBuffer) -> CGImage? {
        context.createCGImage(CIImage(cvPixelBuffer: buffer), from: CGRect(
            x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)
        ))
    }

    /// Writes `image` to `file` (PNG or JPEG by its extension); whether it was written.
    nonisolated static func write(_ image: CGImage, to file: URL) -> Bool {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let type = file.pathExtension.lowercased() == "png" ? UTType.png : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }

    private static let context = CIContext()

    /// The buffer's size at its pixel aspect ratio (an anamorphic video's wider than it is stored).
    private static func displaySize(_ buffer: CVPixelBuffer) -> CGSize {
        let width = CGFloat(CVPixelBufferGetWidth(buffer))
        let height = CGFloat(CVPixelBufferGetHeight(buffer))
        guard let aspect = CVBufferCopyAttachment(buffer, kCVImageBufferPixelAspectRatioKey, nil) as? [CFString: Int],
              let across = aspect[kCVImageBufferPixelAspectRatioHorizontalSpacingKey],
              let down = aspect[kCVImageBufferPixelAspectRatioVerticalSpacingKey], across > 0, down > 0
        else { return CGSize(width: width, height: height) }
        return CGSize(width: (width * CGFloat(across) / CGFloat(down)).rounded(), height: height)
    }
}
