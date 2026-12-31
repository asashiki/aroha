import ArohaCore
import ArohaPlayer
import Foundation
import Photos

/// Pictures the viewer keeps. The system asks for permission with the first one.
enum Album {
    private struct Refused: LocalizedError { var errorDescription: String? { "没有存照片的权限，在系统设置里打开" } }

    /// Photos works on a queue of its own.
    private static func add(_ change: @escaping @Sendable () -> Void) async throws {
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { throw Refused() }
        try await PHPhotoLibrary.shared().performChanges(change)
    }

    static func add(pictureAt url: URL) async throws {
        let (data, answer) = try await URLSession.shared.data(from: url)
        if let answer = answer as? HTTPURLResponse, answer.statusCode != 200 { throw URLError(.badServerResponse) }
        try await add { PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil) }
    }

    /// The player writes a file, which nobody would find on a phone.
    @MainActor static func keepScreenshot() async {
        let player = PlayerModel.shared
        guard let file = await player.screenshot() else { return }
        do {
            try await add {
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = true
                PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: file, options: options)
            }
            player.osdMessage = "已存到相册"
        } catch {
            try? FileManager.default.removeItem(at: file)
            player.osdMessage = "截图没存下来：\(error.localizedDescription)"
        }
    }
}
