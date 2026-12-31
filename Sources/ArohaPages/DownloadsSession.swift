import Foundation
import ArohaPlayer

/// URLSession delegate (its own queue): moves finished files into place before the temp file vanishes, reports to the
/// main actor through the closures.
final class DownloadsSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var ids: [Int: (id: String, dest: URL, access: FilmAccess?)] = [:]
    private var lastReport: [Int: Date] = [:]
    private var moveErrors: [Int: String] = [:]
    var onProgress: (@Sendable (String, Int64, Int64) -> Void)?
    var onFinish: (@Sendable (String, String?, Data?) -> Void)?

    /// `access` signs in where the film's server asks for it.
    func register(_ task: URLSessionTask, id: String, destination: URL, access: FilmAccess?) {
        lock.lock(); ids[task.taskIdentifier] = (id, destination, access); lock.unlock()
    }

    private func entry(_ task: URLSessionTask) -> (id: String, dest: URL, access: FilmAccess?)? {
        lock.lock(); defer { lock.unlock() }
        return ids[task.taskIdentifier]
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let answer = entry(task)?.access?.answer(challenge) ?? (.performDefaultHandling, nil)
        completionHandler(answer.0, answer.1)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let e = entry(downloadTask) else { return }
        lock.lock()
        let last = lastReport[downloadTask.taskIdentifier] ?? .distantPast
        let due = Date().timeIntervalSince(last) > 0.5
        if due { lastReport[downloadTask.taskIdentifier] = Date() }
        lock.unlock()
        if due { onProgress?(e.id, totalBytesWritten, totalBytesExpectedToWrite) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let e = entry(downloadTask) else { return }
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 200
        if !(200..<300).contains(code) {
            lock.lock(); moveErrors[downloadTask.taskIdentifier] = "服务器返回 HTTP \(code)"; lock.unlock()
            return
        }
        do {
            try? FileManager.default.removeItem(at: e.dest)
            try FileManager.default.moveItem(at: location, to: e.dest)
        } catch {
            lock.lock(); moveErrors[downloadTask.taskIdentifier] = "保存文件失败：\(error.localizedDescription)"; lock.unlock()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let e = entry(task) else { return }
        lock.lock()
        ids[task.taskIdentifier] = nil
        lastReport[task.taskIdentifier] = nil
        let moveError = moveErrors.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        if let error = error as NSError? {
            // Cancelled for a pause: the store already moved on.
            if error.code == NSURLErrorCancelled, error.userInfo[NSURLSessionDownloadTaskResumeData] == nil { return }
            let data = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
            if error.code == NSURLErrorCancelled { return }
            onFinish?(e.id, error.localizedDescription, data)
        } else {
            onFinish?(e.id, moveError, nil)
        }
    }
}
