import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI
import Nuke
import NukeUI
import ArohaCore

/// Nuke pipeline for server artwork: disk cache of the original bytes (keyed by URL), decompression off the main
/// thread, downsampled decoding to the size a card draws at, a bounded memory cache. Call `setUp()` once at launch
/// (RootView does it); images requested before fall back to Nuke's shared default.
@MainActor
public enum ArtworkPipeline {
    private static var done = false
    private static var cachedBackingScale: CGFloat?
    private static var cachedQuality: ArtworkQuality?

    /// Cached display scale factor (updated automatically when screen parameters change) so hot scroll frames
    /// never query `NSScreen.main` per card.
    public static var backingScale: CGFloat {
        if let s = cachedBackingScale { return s }
        let s = screenScale
        cachedBackingScale = s
        return s
    }

    private static var screenScale: CGFloat {
        #if os(macOS)
        max(NSScreen.main?.backingScaleFactor ?? 2, 2)
        #else
        UIScreen.main.scale
        #endif
    }

    /// Cached artwork quality (updated automatically on `UserDefaults.didChangeNotification`) so hot scroll frames
    /// never hit `UserDefaults` per card.
    public static var currentQuality: ArtworkQuality {
        if let q = cachedQuality { return q }
        let q = ArtworkQuality(rawValue: Settings.string(.artworkQuality, default: "high")) ?? .high
        cachedQuality = q
        return q
    }

    public static func setUp() {
        guard !done else { return }
        done = true
        cachedBackingScale = screenScale
        cachedQuality = ArtworkQuality(rawValue: Settings.string(.artworkQuality, default: "high")) ?? .high

        #if os(macOS)
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                cachedBackingScale = screenScale
            }
        }
        #endif
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                cachedQuality = ArtworkQuality(rawValue: Settings.string(.artworkQuality, default: "high")) ?? .high
            }
        }

        let session = URLSessionConfiguration.default
        session.urlCache = nil
        session.timeoutIntervalForRequest = 20
        session.httpMaximumConnectionsPerHost = 8
        var config = ImagePipeline.Configuration(dataLoader: DataLoader(configuration: session))
        config.isDecompressionEnabled = true
        config.dataCachePolicy = .storeOriginalData
        config.isProgressiveDecodingEnabled = false
        config.dataLoadingQueue = TaskQueue(maxConcurrentOperationCount: 8)
        config.imageProcessingQueue = TaskQueue(maxConcurrentOperationCount: 4)
        config.imageDecompressingQueue = TaskQueue(maxConcurrentOperationCount: 4)
        let memory = ImageCache(costLimit: 384 * 1024 * 1024, countLimit: 1500)
        config.imageCache = memory
        let cacheMB = max(128, Settings.int(.artworkCacheMB, default: 1024))
        if let cache = try? DataCache(path: cacheFolder) {
            cache.sizeLimit = cacheMB * 1024 * 1024
            config.dataCache = cache
        }
        ImagePipeline.shared = ImagePipeline(configuration: config)
    }

    public static func updateCacheLimit(megabytes: Int) {
        let clamped = max(128, megabytes)
        if let cache = ImagePipeline.shared.configuration.dataCache as? DataCache {
            cache.sizeLimit = clamped * 1024 * 1024
        }
    }

    /// For pictures whose address can't be their name. Kept with the server artwork: one size limit, one clearing.
    public static func storedPicture(named name: String) async -> Data? {
        let cache = ImagePipeline.shared.configuration.dataCache
        return await Task.detached(priority: .userInitiated) { cache?.cachedData(for: name) }.value
    }

    public static func storePicture(_ data: Data, named name: String) {
        ImagePipeline.shared.configuration.dataCache?.storeData(data, for: name)
    }

    nonisolated public static var cacheFolder: URL { caches.appendingPathComponent("Aroha/artwork", isDirectory: true) }

    /// Pictures on the pages of modules, kept as long as their sites allow. One file may take up to 5% of the capacity.
    nonisolated public static let modulePictures = URLCache(
        memoryCapacity: 0, diskCapacity: 128 << 20, directory: caches.appendingPathComponent("Aroha/module-pictures", isDirectory: true))

    nonisolated private static var caches: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0] }

    /// Bytes of artwork on disk.
    nonisolated public static func diskSize() -> Int64 {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: cacheFolder, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in e {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total + Int64(modulePictures.currentDiskUsage)
    }

    public static func clear() {
        ImagePipeline.shared.cache.removeAll()
        modulePictures.removeAllCachedResponses()
    }

    /// Pixel width to ask the server for when drawing `points` wide (respects cached `currentQuality`).
    public static func pixels(_ points: CGFloat) -> Int {
        switch currentQuality {
        case .original:
            return 2560
        case .high:
            let px = Int((points * 2.5).rounded(.up))
            let steps = [320, 480, 640, 960, 1280, 1600, 1920, 2560]
            return steps.first { $0 >= px } ?? px
        case .standard:
            let raw = Int((points * 2.0).rounded(.up))
            let px = points >= 200 ? max(raw, 640) : raw
            let steps = [240, 320, 480, 640, 800, 1000, 1280, 1600, 1920, 2560]
            return steps.first { $0 >= px } ?? px
        }
    }
}

/// Server artwork, downsampled to `size`, with a grey placeholder while it loads. When there is none, `title` stands in
/// its place, else a symbol.
public struct ArtworkImage: View, Equatable {
    let url: URL?
    let size: CGSize?
    let symbol: String
    let title: String?
    let contentMode: ContentMode
    let fadeIn: Bool
    let isSoft: Bool

    /// `isSoft`: only the colours of the picture, for a background larger than it is sharp.
    public init(_ url: URL?, size: CGSize?, symbol: String = "tv", title: String? = nil, contentMode: ContentMode = .fill, fadeIn: Bool = true,
                isSoft: Bool = false) {
        self.url = url; self.size = size; self.symbol = symbol; self.title = title; self.contentMode = contentMode; self.fadeIn = fadeIn
        self.isSoft = isSoft
    }

    public nonisolated static func == (lhs: ArtworkImage, rhs: ArtworkImage) -> Bool {
        lhs.url == rhs.url && lhs.size == rhs.size && lhs.symbol == rhs.symbol && lhs.title == rhs.title
            && lhs.contentMode == rhs.contentMode && lhs.fadeIn == rhs.fadeIn && lhs.isSoft == rhs.isSoft
    }

    public var body: some View {
        if let url {
            LazyImage(request: request(url), transaction: Transaction(animation: fadeIn ? .easeOut(duration: 0.18) : nil)) { state in
                if let image = state.image {
                    image.resizable().aspectRatio(contentMode: contentMode)
                } else if state.error != nil {
                    placeholder(showSymbol: true)
                } else {
                    placeholder(showSymbol: false)
                }
            }
            .priority(.normal)
            .onDisappear(.lowerPriority)
        } else {
            placeholder(showSymbol: true)
        }
    }

    @MainActor private func request(_ url: URL) -> ImageRequest {
        if isSoft {
            // Small first: the blur costs little then, and is done once.
            return ImageRequest(url: url, processors: [
                .resize(size: CGSize(width: 160, height: 240), unit: .pixels, contentMode: .aspectFill, crop: false, upscale: false),
                .gaussianBlur(radius: 10),
            ])
        }
        guard ArtworkPipeline.currentQuality != .original, let size, size.width > 0, size.height > 0 else {
            return ImageRequest(url: url)
        }
        let scale = ArtworkPipeline.backingScale
        let pixelSize = CGSize(width: ceil(size.width * scale), height: ceil(size.height * scale))
        return ImageRequest(url: url, processors: [.resize(size: pixelSize, unit: .pixels, contentMode: .aspectFill, crop: false, upscale: false)])
    }

    private func placeholder(showSymbol: Bool) -> some View {
        ZStack {
            Theme.surfaceHighest.opacity(0.55)
            if showSymbol, let title, !title.isEmpty {
                Text(title)
                    .font(.system(size: min(16, max(11, (size?.width ?? 80) * 0.095)), weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .minimumScaleFactor(0.8)
                    .padding(10)
            } else if showSymbol {
                Image(systemName: symbol)
                    .font(.system(size: min(36, max(14, (size?.width ?? 80) * 0.22)), weight: .regular))
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
    }
}

/// A transparent clear-logo, fitted and leading-aligned; flips `failed` when it can't load (callers show the title).
public struct ArtworkLogo: View {
    let url: URL
    @Binding var failed: Bool
    public init(url: URL, failed: Binding<Bool>) { self.url = url; self._failed = failed }
    public var body: some View {
        LazyImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.18))) { state in
            if let image = state.image {
                image.resizable().aspectRatio(contentMode: .fit)
            } else {
                Color.clear.frame(height: 90)
            }
        }
        .onCompletion { result in
            if case .failure = result { failed = true }
        }
    }
}
