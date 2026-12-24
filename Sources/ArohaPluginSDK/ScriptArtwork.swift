import AppKit
import ImageIO
import ArohaCore
import ArohaDesign

/// Pictures for the pages of one script plugin. The script never learns whether one could be loaded, or from where.
@MainActor
final class ScriptArtwork: PageArtwork {
    private let site: @MainActor (URL) async -> Data?
    private let places: @MainActor (String) -> [WorkPlace]
    private let cache = NSCache<NSString, NSImage>()
    private var loading: [String: Task<NSImage?, Never>] = [:]
    private var isClosed = false

    /// `site` downloads through the plugin's own rules; `places` tells where a work is.
    init(site: @escaping @MainActor (URL) async -> Data?, places: @escaping @MainActor (String) -> [WorkPlace]) {
        self.site = site; self.places = places
        cache.totalCostLimit = 64 << 20
    }

    func cached(_ image: PageImage, width: CGFloat) -> NSImage? { cache.object(forKey: Self.key(image, Self.pixels(width)) as NSString) }

    /// Goes on when the view that asked has scrolled away: it will probably be back.
    func load(_ image: PageImage, width: CGFloat) async -> NSImage? {
        if let ready = cached(image, width: width) { return ready }
        let pixels = Self.pixels(width), key = Self.key(image, pixels)
        if let running = loading[key] { return await running.value }
        guard !isClosed else { return nil }
        let task = Task { [weak self] () -> NSImage? in
            let picture = await self?.fetch(image, pixels)
            self?.loading[key] = nil
            if let picture { self?.cache.setObject(picture.image, forKey: key as NSString, cost: picture.bytes) }
            return picture?.image
        }
        loading[key] = task
        return await task.value
    }

    func close() {
        isClosed = true
        loading.values.forEach { $0.cancel() }
        cache.removeAllObjects()
        waiting.forEach { $0.resume() }
        waiting = []
    }

    private static func key(_ image: PageImage, _ pixels: Int) -> String {
        switch image {
        case .site(let url): "\(pixels) \(url.absoluteString)"
        case .work(let work): "\(pixels) work \(work)"
        }
    }

    /// Few sizes, so that nearly equal widths share a picture.
    private static func pixels(_ width: CGFloat) -> Int { [64, 128, 320, 480, 640].first { CGFloat($0) >= width * 2 } ?? 1080 }

    private func fetch(_ image: PageImage, _ pixels: Int) async -> (image: NSImage, bytes: Int)? {
        await enter()
        defer { leave() }
        guard !isClosed else { return nil }
        let data = switch image {
        case .site(let url): await site(url)
        case .work(let work): await poster(work, pixels)
        }
        guard let data, !isClosed, let picture = await PictureDecoder.shared.decode(data, pixels: pixels), !isClosed else { return nil }
        return (NSImage(cgImage: picture, size: .zero), picture.bytesPerRow * picture.height)
    }

    /// No cache on disk: the address of a Plex picture has the token in it.
    private static let library: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    /// From the media server. The address stays in here.
    private func poster(_ work: String, _ pixels: Int) async -> Data? {
        for place in places(work) {
            guard !isClosed, let client = ServerManager.shared.client(place.server) else { continue }
            var url: URL?
            if let number = place.season, let season = try? await client.seasons(seriesId: place.series).first(where: { $0.index == number }) {
                url = client.imageURL(for: season, kind: .primary, maxWidth: pixels)
            }
            if url == nil, let item = try? await client.item(place.series) { url = client.imageURL(for: item, kind: .primary, maxWidth: pixels) }
            guard let url, let (data, response) = try? await Self.library.data(for: URLRequest(url: url, timeoutInterval: 20)),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            return data
        }
        return nil
    }

    // MARK: Six at a time

    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    private func enter() async {
        if running < 6 { running += 1 } else if !isClosed { await withCheckedContinuation { waiting.append($0) } }
    }

    /// Hands the place on.
    private func leave() {
        if waiting.isEmpty { running -= 1 } else { waiting.removeFirst().resume() }
    }
}

/// Off the main thread, and one at a time: a large picture takes up to 200 MB while it is decoded.
private actor PictureDecoder {
    static let shared = PictureDecoder()

    private static let types: Set<String> = [
        "public.jpeg", "public.png", "org.webmproject.webp", "com.compuserve.gif", "public.heic", "public.avif",
    ]

    /// Scaled down to fill a poster `pixels` wide, never up.
    func decode(_ data: Data, pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String?, Self.types.contains(type),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
              // The size is only claimed until it is decoded, and a small file can claim a lot.
              width > 0, height > 0, width <= 50_000_000 / height else { return nil }
        let scale = min(1, max(Double(pixels) / Double(width), Double(pixels) * 1.5 / Double(height)))
        let longest = min((Double(max(width, height)) * scale).rounded(.up), Double(pixels) * 4)
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: Int(longest),
        ] as CFDictionary)
    }
}
