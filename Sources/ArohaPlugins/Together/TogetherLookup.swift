import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ArohaCore
import ArohaDesign
import ArohaTogether

/// The "same episode" questions, in the middle of the window.
struct TogetherLookup: View {
    var body: some View {
        let room = TogetherRoom.shared
        ZStack {
            if let lookup = room.lookup {
                let card = TogetherLookupCard(
                    lookup: lookup,
                    hasServer: !ServerManager.shared.accounts.isEmpty,
                    accept: { room.accept($0) },
                    reject: { room.reject() },
                    // The room can move on while the file window is open: the file belongs to what the card showed.
                    chooseFile: { media in TogetherFileChooser.choose { room.chooseFile($0, for: media) } },
                    onlyChat: { room.onlyChat() })
                // A quick search shows nothing at all.
                if lookup == .searching { TogetherDelayed { card } } else { card }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shows its content only when it is still wanted after half a second.
private struct TogetherDelayed<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var isDue = false

    var body: some View {
        // An empty view would not run the task.
        content
            .opacity(isDue ? 1 : 0)
            .allowsHitTesting(isDue)
            .accessibilityHidden(!isDue)
            .task {
                try? await Task.sleep(for: .milliseconds(500))
                if !Task.isCancelled { withAnimation(Motion.appear) { isDue = true } }
            }
    }
}

struct TogetherLookupCard: View {
    let lookup: TogetherRoom.Lookup
    var hasServer = true
    var accept: (TogetherCandidate) -> Void = { _ in }
    var reject: () -> Void = {}
    var chooseFile: (WatchMedia) -> Void = { _ in }
    var onlyChat: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            switch lookup {
            case .searching:
                Text("正在找这一集…").font(.system(size: FontSize.text, weight: .medium))
            case .ask(let candidate):
                heading("是这一集吗？")
                title(candidate.title)
                Text(candidate.source).font(.system(size: FontSize.footnote)).foregroundStyle(TogetherLook.ink.opacity(0.55))
                    .lineLimit(1).padding(.top, 4)
                HStack(spacing: 10) {
                    TogetherWideButton(title: "不是", isPrimary: false, action: reject)
                    TogetherWideButton(title: "是") { accept(candidate) }
                }
                .padding(.top, 18)
            case .missing(let media):
                heading(hasServer ? "你的媒体库里没有这一集" : "选一下你下载好的这一集")
                title(media.episode.map { "\(media.title) 第 \($0) 集" } ?? media.title)
                TogetherWideButton(title: "选一个视频文件", symbol: "folder") { chooseFile(media) }.padding(.top, 18)
                TogetherWideButton(title: "先只聊天", isPrimary: false, action: onlyChat).padding(.top, 8)
            }
        }
        .foregroundStyle(TogetherLook.ink)
        .padding(20)
        .frame(width: lookup == .searching ? nil : 320)
        .togetherGlass(cornerRadius: Radius.panel)
    }

    private func heading(_ text: String) -> some View { Text(text).font(.system(size: FontSize.subtitle, weight: .semibold)) }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: FontSize.text))
            .foregroundStyle(TogetherLook.ink.opacity(0.8))
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 10)
    }
}

/// The one place a file is picked for the room. Closing it leaves the card as it was.
@MainActor enum TogetherFileChooser {
    private static var panel: NSOpenPanel?

    static func choose(_ chosen: @escaping (URL) -> Void) {
        guard panel == nil else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.movie, .video]
            + ["mkv", "webm", "ts", "m2ts", "flv", "wmv", "rmvb"].compactMap { UTType(filenameExtension: $0) }
        Self.panel = panel
        Task {
            let response = await panel.begin()
            // Not the current window any more: `close()` took it away, so this is no answer.
            guard Self.panel === panel else { return }
            Self.panel = nil
            if response == .OK, let url = panel.url { chosen(url) }
        }
    }

    /// Takes the window away without a choice.
    static func close() {
        let open = panel
        panel = nil
        open?.cancel(nil)
    }
}
