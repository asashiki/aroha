import SwiftUI
import ArohaCore
import ArohaPages
import ArohaDesign

/// Channels with what's on now and next.
struct LiveTVView: View {
    let serverId: String
    @State private var channels: [MediaItem] = []
    @State private var guide: [String: [GuideProgram]] = [:]
    @State private var loading = true
    @State private var error: String?
    @State private var filter = ""
    @State private var hoveredChannel: String?
    @Environment(\.dimens) private var dimens
    private var app: AppState { AppState.shared }

    var body: some View {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = q.isEmpty ? channels : channels.filter { $0.title.lowercased().contains(q) || ($0.channelNumber ?? "").contains(q) }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 10) {
                    if !shown.isEmpty {
                        Text("\(shown.count) 个频道")
                            .font(.system(size: FontSize.text, weight: .medium).monospacedDigit())
                            .foregroundStyle(Theme.tertiaryText)
                    }
                    if loading { ProgressView().controlSize(.small) }
                    Spacer(minLength: 12)
                    ArohaSearchField("筛选频道…", text: $filter)
                }
                if let error { ErrorBanner(error) { Task { await load() } } }
                if channels.isEmpty && loading {
                    LoadingStateView("正在载入频道…").frame(height: 300)
                } else if channels.isEmpty && error == nil {
                    EmptyStateView(symbol: "antenna.radiowaves.left.and.right", title: "没有频道").frame(height: 300)
                } else {
                    TimelineView(.periodic(from: .now, by: 60)) { ctx in
                        ArohaListBox {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(shown.enumerated()), id: \.element.id) { i, ch in
                                    if i > 0 { ArohaHairline() }
                                    row(ch, now: ctx.date)
                                }
                            }
                        }
                    }
                }
            }
            .padding(dimens.screenPadding)
        }
        .background(Theme.background)
        .navigationTitle("直播")
        .task(id: app.refreshTick) { await load() }
    }

    private func row(_ ch: MediaItem, now: Date) -> some View {
        let programs = (guide[ch.ref.itemId] ?? []).filter { $0.end > now }.sorted { $0.start < $1.start }
        let current = programs.first { $0.start <= now }
        let next = programs.first { $0.start > now }
        return Button { Task { await Actions.play(ch) } } label: {
            HStack(spacing: 14) {
                Text(ch.channelNumber ?? "")
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(width: 36, alignment: .trailing)
                ArtworkImage(Cards.artwork(ch, shape: .square, width: 44), size: CGSize(width: 44, height: 44),
                             symbol: "antenna.radiowaves.left.and.right", contentMode: .fit)
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
                Text(ch.title).font(.system(size: FontSize.text, weight: .semibold)).lineLimit(1).frame(width: 160, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    if let current {
                        HStack(spacing: 6) {
                            Text("正在播出").font(.caption2.weight(.bold)).foregroundStyle(Theme.onLive)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Theme.live, in: RoundedRectangle(cornerRadius: Radius.tag))
                            Text(current.title).font(.system(size: FontSize.text)).lineLimit(1)
                            Text("\(Format.time(current.start))–\(Format.time(current.end))").font(.caption.monospacedDigit()).foregroundStyle(Theme.tertiaryText)
                        }
                        let p = now.timeIntervalSince(current.start) / max(current.end.timeIntervalSince(current.start), 1)
                        ProgressView(value: min(max(p, 0), 1)).progressViewStyle(.linear).tint(Theme.accent).frame(maxWidth: 260)
                    } else {
                        Text("暂无节目信息").font(.callout).foregroundStyle(Theme.tertiaryText)
                    }
                }
                Spacer(minLength: 12)
                if let next {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("接下来 \(Format.time(next.start))").font(.caption).foregroundStyle(Theme.tertiaryText)
                        Text(next.title).font(.callout).foregroundStyle(Theme.secondaryText).lineLimit(1)
                    }
                    .frame(maxWidth: 240, alignment: .trailing)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 62)
            .background(hoveredChannel == ch.id ? Theme.surfaceHover : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hoveredChannel = ch.id } else if hoveredChannel == ch.id { hoveredChannel = nil }
        }
        .contextMenu { ItemContextMenu(item: ch) }
    }

    private func load() async {
        let key = "\(serverId)/livetv/channels"
        if channels.isEmpty, let cached = await MediaCache.shared.valueAsync([MediaItem].self, key: key) {
            channels = cached
            loading = false
        }
        guard let client = ServerManager.shared.client(serverId) else { error = "服务器未登录"; return }
        loading = true
        defer { loading = false }
        do {
            let list = try await client.liveChannels()
            channels = list
            error = nil
            MediaCache.shared.store(list, key: key)
            let now = Date()
            let programs = try await client.guide(channelIds: list.map(\.ref.itemId), from: now.addingTimeInterval(-3 * 3600), to: now.addingTimeInterval(6 * 3600))
            guide = Dictionary(grouping: programs, by: \.channelId)
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }
}
