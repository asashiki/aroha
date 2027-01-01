import AppKit

@MainActor
enum CommunityNav {
    static func openWeb(_ s: String) {
        if let url = URL(string: s) { NSWorkspace.shared.open(url) }
    }
}
