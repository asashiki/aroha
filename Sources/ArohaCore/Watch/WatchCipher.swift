import CryptoKit
import Foundation

/// Seals what members tell each other. The room number is bound in, so a message cannot be replayed into another room.
struct WatchCipher: Sendable {
    private let key: SymmetricKey
    private let bound: Data

    init(_ invite: WatchInvite) {
        key = invite.key
        bound = Data("aroha-watch/1/\(invite.room)".utf8)
    }

    /// base64url of nonce, ciphertext and tag.
    func seal(_ plain: Data, nonce: AES.GCM.Nonce = .init()) -> String {
        // Fails only for a key of the wrong size; the combined form exists for every 12-byte nonce.
        try! AES.GCM.seal(plain, using: key, nonce: nonce, authenticating: bound).combined!.base64URL
    }

    func open(_ body: String) -> Data? {
        guard let data = Data(base64URL: body), let box = try? AES.GCM.SealedBox(combined: data) else { return nil }
        return try? AES.GCM.open(box, using: key, authenticating: bound)
    }
}
