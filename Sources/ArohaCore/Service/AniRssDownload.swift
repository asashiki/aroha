import CryptoKit
import Foundation

/// Gets a pinned file, going on where an earlier attempt stopped, also at another address.
enum AniRssDownload {
    private static let rounds = 3
    /// The first time round a slow address is left for the next one, later it is good enough.
    private static let slow: Int64 = 512 * 1024

    /// Bytes already here, of a finished or an unfinished file.
    static func present(_ package: AniRssPackage, in folder: URL) -> Int64 {
        [folder.appendingPathComponent(package.sha256), part(package, folder)].lazy.compactMap(size).first ?? 0
    }

    static func isFetched(_ package: AniRssPackage, in folder: URL) -> Bool { size(folder.appendingPathComponent(package.sha256)) != nil }

    /// Checks what `isFetched` only sees. A damaged one is removed.
    static func fetched(_ package: AniRssPackage, in folder: URL) async throws -> URL? {
        let file = folder.appendingPathComponent(package.sha256)
        guard size(file) != nil else { return nil }
        if try hash(file) == package.sha256 { return file }
        try FileManager.default.removeItem(at: file)
        return nil
    }

    /// Returns the checked file. `progress` gets the bytes so far.
    static func fetch(_ package: AniRssPackage, into folder: URL, stall: Duration, protocols: [AnyClass] = [],
                      progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let file = folder.appendingPathComponent(package.sha256), part = part(package, folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let file = try await fetched(package, in: folder) { return file }
        var isDamaged = false
        for round in 0..<rounds {
            if round > 0 { try await Task.sleep(for: stall * round / 5) }
            for address in package.addresses {
                do {
                    if size(part) != package.size {
                        try await Transfer(address, to: part, size: package.size, progress: progress)
                            .run(protocols, stall: stall, atLeast: round == 0 ? slow : 1)
                    }
                    guard try hash(part) == package.sha256 else {
                        isDamaged = true
                        try FileManager.default.removeItem(at: part)
                        progress(0)
                        throw AniRssProblem("wrong sha256")
                    }
                    try FileManager.default.moveItem(at: part, to: file)
                    return file
                } catch {
                    try Task.checkCancellation()
                    Log.warn("ani-rss", "download from \(address.host() ?? "?"): \(error.localizedDescription)")
                }
            }
        }
        throw AniRssProblem(isDamaged ? "下载的文件不完整，请再试一次" : "下载没完成，检查一下网络再试")
    }

    private static func part(_ package: AniRssPackage, _ folder: URL) -> URL { folder.appendingPathComponent(package.sha256 + ".part") }

    private static func size(_ file: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value
    }

    static func hash(_ file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// One request. Its callbacks arrive on one serial queue, which guards everything mutable here.
    private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let address: URL
        private let part: URL
        private let size: Int64
        private let progress: @Sendable (Int64) -> Void
        private let queue = OperationQueue()
        private var handle: FileHandle?
        private var count: Int64 = 0
        private var problem: (any Error)?
        private var done: CheckedContinuation<Void, any Error>?

        init(_ address: URL, to part: URL, size: Int64, progress: @escaping @Sendable (Int64) -> Void) {
            self.address = address; self.part = part; self.size = size; self.progress = progress
            queue.maxConcurrentOperationCount = 1
        }

        func run(_ protocols: [AnyClass], stall: Duration, atLeast: Int64) async throws {
            if !FileManager.default.fileExists(atPath: part.path) { try Data().write(to: part) }
            let handle = try FileHandle(forWritingTo: part)
            defer { try? handle.close() }
            count = Int64(try handle.seekToEnd())
            if count > size {
                try handle.truncate(atOffset: 0)
                count = 0
            }
            self.handle = handle

            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.protocolClasses = protocols + (configuration.protocolClasses ?? [])
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
            defer { session.invalidateAndCancel() }
            var request = URLRequest(url: address)
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            if count > 0 { request.setValue("bytes=\(count)-", forHTTPHeaderField: "Range") }
            let task = session.dataTask(with: request)
            let watch = Task {
                var last = self.received()
                while true {
                    try await Task.sleep(for: stall)
                    let now = self.received()
                    if now < last + atLeast { return task.cancel() }
                    last = now
                }
            }
            defer { watch.cancel() }
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { done in
                    queue.addOperation {
                        self.done = done
                        task.resume()
                    }
                }
            } onCancel: { task.cancel() }
        }

        /// Everything that arrived in this request, also what replaced an earlier part.
        private var arrived: Int64 = 0
        private func received() -> Int64 {
            var value: Int64 = 0
            queue.addOperations([BlockOperation { value = self.arrived }], waitUntilFinished: true)
            return value
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
            let http = response as? HTTPURLResponse
            switch http?.statusCode {
            case 206 where http?.value(forHTTPHeaderField: "Content-Range") == "bytes \(count)-\(size - 1)/\(size)":
                break
            // The server ignores the range. A page in place of the file has another length.
            case 200 where [size, -1].contains(response.expectedContentLength):
                do {
                    try handle?.truncate(atOffset: 0)
                    count = 0
                } catch { problem = error }
            default:
                problem = AniRssProblem("HTTP \(http?.statusCode ?? 0)")
            }
            completionHandler(problem == nil ? .allow : .cancel)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard problem == nil else { return }
            do {
                guard count + Int64(data.count) <= size else { throw AniRssProblem("too long") }
                try handle?.write(contentsOf: data)
                count += Int64(data.count)
                arrived += Int64(data.count)
                progress(count)
            } catch {
                problem = error
                dataTask.cancel()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            if let error = problem ?? error {
                done?.resume(throwing: error)
            } else if count < size {
                done?.resume(throwing: AniRssProblem("ended early"))
            } else {
                done?.resume()
            }
            done = nil
        }
    }
}
