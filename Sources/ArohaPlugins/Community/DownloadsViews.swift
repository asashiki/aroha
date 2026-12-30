import SwiftUI
import AppKit
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// Plays a downloaded record while preserving its `MediaItem` metadata when available.
@MainActor
private func playDownloaded(_ record: DownloadRecord) {
    if let item = record.item {
        PlaybackLauncher.shared.playFile(record.fileURL, of: item)
        PlayerModel.shared.bringForward()
    } else {
        PlaybackLauncher.shared.playFile(record.fileURL)
        PlayerModel.shared.bringForward()
    }
}

/// 下载: every download with progress, pause / resume, delete, play, show in Finder. What 自动追番 is downloading is
/// listed with them while that module is on.
struct DownloadsPage: View {
    @State private var store = DownloadsStore.shared
    @State private var shows: [ShowDownload] = []
    @Environment(\.pageCovered) private var isCovered

    private static let autoId = "aroha.anirss"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("下载").font(.title.weight(.bold))
                if let summary { Text(summary).font(.system(size: FontSize.text)).foregroundStyle(Theme.tertiaryText) }
                Spacer()
                Button {
                    NSWorkspace.shared.open(store.folderURL)
                } label: { Label("打开下载文件夹", systemImage: "folder") }
            }
            .padding(.horizontal, 32)
            .padding(.top, 26)
            .padding(.bottom, 14)
            if store.records.isEmpty, shows.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "arrow.down.circle").font(.system(size: FontSize.empty)).foregroundStyle(Theme.tertiaryText)
                    Text("还没有下载").font(.title3.weight(.semibold))
                    Text("在电影或剧集上点右键，选「下载」即可离线观看。").foregroundStyle(Theme.tertiaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(shows) { ShowRow(show: $0).listRowSeparator(.visible) }
                    ForEach(store.records) { r in
                        DownloadRow(record: r).listRowSeparator(.visible)
                    }
                }
                .listStyle(.inset)
            }
        }
        .background(PageBackground())
        .navigationTitle("下载")
        .task { store.startQueued() }
        .task(id: [isAutoRunning, isCovered]) { await followShows() }
    }

    private var isAutoRunning: Bool {
        let host = PluginHost.shared
        return host.isActive(Self.autoId) && host.usesService(Self.autoId) && host.service.status.state == .running
    }

    private func followShows() async {
        guard isAutoRunning else { return shows = [] }
        while !isCovered, !Task.isCancelled {
            // The names the module's own page uses.
            let names = ShowDownload.Name.all(UserDefaults.standard.dictionary(forKey: "plugin.\(Self.autoId).folders") ?? [:])
            if let found = try? await PluginHost.shared.service.downloads(names: names), !Task.isCancelled, found != shows { shows = found }
            try? await Task.sleep(for: .seconds(shows.isEmpty ? 30 : 3))
        }
    }

    private var summary: String? {
        let done = store.records.filter { $0.state == .done }
        guard !done.isEmpty else { return nil }
        let bytes = done.reduce(Int64(0)) { $0 + $1.total }
        return "\(done.count) 个已下载 · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
    }
}

/// The look of a row, whoever downloads it.
private struct DownloadLine<Actions: View>: View {
    let cover: URL?
    let symbol: String
    let title: String
    let subtitle: String?
    /// nil: no bar.
    let progress: Double?
    let status: String
    var isFailed = false
    @ViewBuilder let actions: Actions

    private static var size: CGSize { CGSize(width: 44, height: 66) }

    var body: some View {
        HStack(spacing: 14) {
            ArtworkImage(cover, size: Self.size, symbol: symbol)
                .frame(width: Self.size.width, height: Self.size.height)
                .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: FontSize.row, weight: .medium)).lineLimit(1)
                if let subtitle, !subtitle.isEmpty { Text(subtitle).font(.system(size: FontSize.body)).foregroundStyle(Theme.tertiaryText).lineLimit(1) }
                if let progress { ProgressView(value: progress).controlSize(.small) }
                Text(status).font(.system(size: FontSize.footnote)).foregroundStyle(isFailed ? Theme.warning : Theme.tertiaryText).lineLimit(1)
            }
            Spacer(minLength: 8)
            actions
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 4)
    }
}

private struct ShowRow: View {
    let show: ShowDownload

    var body: some View {
        DownloadLine(cover: show.cover, symbol: "tv", title: show.title, subtitle: show.episode.map { "第 \($0) 集" },
                     progress: show.progress, status: status) { EmptyView() }
    }

    private var status: String {
        if show.isQueued { return "排队中" }
        if show.isIdle { return "暂无资源" }
        guard let size = show.size else { return "正在找资源" }
        return "下载中 \(Int(show.progress * 100))% · \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))"
    }
}

private struct DownloadRow: View {
    let record: DownloadRecord
    @State private var store = DownloadsStore.shared

    var body: some View {
        DownloadLine(cover: cover, symbol: icon, title: record.title, subtitle: record.subtitle,
                     progress: [.downloading, .paused, .queued].contains(record.state) ? record.progress : nil,
                     status: statusLine, isFailed: record.state == .failed) {
            switch record.state {
            case .done:
                Button { playDownloaded(record) } label: { Image(systemName: "play.fill") }.help("播放")
                Button { NSWorkspace.shared.activateFileViewerSelecting([record.fileURL]) } label: { Image(systemName: "folder") }.help("在访达中显示")
            case .downloading, .queued:
                Button { store.pause(record.id) } label: { Image(systemName: "pause.fill") }.help("暂停")
            case .paused, .failed:
                Button { store.resume(record.id) } label: { Image(systemName: "arrow.clockwise") }.help(record.state == .failed ? "重试" : "继续")
            }
            Button(role: .destructive) { store.delete(record.id) } label: { Image(systemName: record.state == .done ? "trash" : "xmark") }
                .help(record.state == .done ? "删除" : "取消")
        }
    }

    /// Of an episode the poster of its show, not the still.
    private var cover: URL? {
        guard let item = record.item, let client = ServerManager.shared.client(item.ref.serverId) else { return nil }
        let width = ArtworkPipeline.pixels(44)
        if item.kind == .episode, let series = item.imageFallbackItemId, let tag = item.imageFallbackTags[.primary] {
            return client.imageURL(itemId: series, kind: .primary, tag: tag, index: 0, maxWidth: width)
        }
        return client.imageURL(for: item, kind: .primary, maxWidth: width)
    }

    /// In place of a cover.
    private var icon: String {
        switch record.state {
        case .done: "checkmark.circle.fill"
        case .downloading: "arrow.down.circle"
        case .queued: "clock"
        case .paused: "pause.circle"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    private var statusLine: String {
        let got = ByteCountFormatter.string(fromByteCount: record.received, countStyle: .file)
        let total = record.total > 0 ? ByteCountFormatter.string(fromByteCount: record.total, countStyle: .file) : "未知大小"
        switch record.state {
        case .done: return "已下载 · \(total)"
        case .downloading: return "下载中 \(Int(record.progress * 100))% · \(got) / \(total)"
        case .queued: return "等待中"
        case .paused: return "已暂停 · \(got) / \(total)"
        case .failed: return "失败：\(record.error ?? "未知错误")"
        }
    }
}

/// "已下载" / "下载中 n%" chip on the detail page.
struct DownloadsBadge: View {
    let ref: ItemRef
    @State private var store = DownloadsStore.shared

    var body: some View {
        if let r = store.record(ref) {
            switch r.state {
            case .done:
                Label("已下载", systemImage: "arrow.down.circle.fill")
                    .font(.system(size: FontSize.body, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.accent.opacity(0.12), in: Capsule())
                    .contextMenu { Button("播放本地文件") { playDownloaded(r) } }
            case .downloading, .queued, .paused:
                Label("下载中 \(Int(r.progress * 100))%", systemImage: "arrow.down.circle")
                    .font(.system(size: FontSize.body, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.surfaceHigh, in: Capsule())
            case .failed:
                EmptyView()
            }
        }
    }
}

/// Module config view: clean grouped card (no nested Form(.grouped)).
struct DownloadsConfigView: View {
    @State private var store = DownloadsStore.shared

    var body: some View {
        let _ = PluginHost.shared.settingsVersion
        ArohaListBox {
            HStack {
                Text("下载位置").font(.system(size: FontSize.text, weight: .medium)).foregroundStyle(Theme.onBackground)
                Spacer()
                Picker("", selection: Binding(get: { store.location }, set: { store.location = $0 })) {
                    Text("影片 / Aroha").tag("movies")
                    Text("Aroha 数据文件夹").tag("plugin")
                }
                .labelsHidden()
                .fixedSize()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            ArohaHairline()
            HStack {
                Text("当前文件夹").font(.system(size: FontSize.text, weight: .medium)).foregroundStyle(Theme.onBackground)
                Spacer(minLength: 12)
                Button {
                    NSWorkspace.shared.open(store.folderURL)
                } label: {
                    HStack(spacing: 4) {
                        Text((store.folderURL.path as NSString).abbreviatingWithTildeInPath)
                            .font(.system(size: FontSize.body, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: FontSize.tag, weight: .medium))
                    }
                    .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }
}
