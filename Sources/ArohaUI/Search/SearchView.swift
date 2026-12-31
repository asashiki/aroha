import SwiftUI
import Observation
import ArohaCore
import ArohaPages
import ArohaDesign

@MainActor @Observable
final class SearchModel {
    struct Group: Identifiable { var id: String; var title: String; var items: [MediaItem]; var style: CardStyle }
    private(set) var groups: [Group] = []
    private(set) var searching = false
    private(set) var errors: [String] = []
    private(set) var term = ""

    /// What one server answered. Not a tuple: the optimizer of Swift 6.4 loses the items of a
    /// `(String, Result<[MediaItem], Error>)` that comes out of a task group, so a release build found nothing.
    private struct Answer: Sendable { var server: String; var result: Result<[MediaItem], Error> }

    /// Shows what each server finds as soon as it answers.
    func search(_ raw: String) async {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { groups = []; errors = []; term = ""; searching = false; return }
        // Debounce: a new keystroke cancels this task during the sleep.
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        searching = true
        defer { if !Task.isCancelled { searching = false } }
        var all: [MediaItem] = []
        var errs: [String] = []
        await withTaskGroup(of: Answer.self) { group in
            for c in ServerManager.shared.allClients {
                let name = c.account.effectiveName
                group.addTask {
                    do { return Answer(server: name, result: .success(try await c.search(q, limit: 60))) }
                    catch { return Answer(server: name, result: .failure(error)) }
                }
            }
            for await answer in group {
                guard !Task.isCancelled else { return }
                switch answer.result {
                case .success(let items): all += items
                case .failure(let e): if !(e is CancellationError) { errs.append("\(answer.server)：\(e.localizedDescription)") }
                }
                show(all, errs, for: q)
            }
        }
        guard !Task.isCancelled else { return }
        show(all, errs, for: q)
    }

    private func show(_ items: [MediaItem], _ errs: [String], for q: String) {
        term = q
        errors = errs
        groups = Self.group(items)
    }

    private static func group(_ items: [MediaItem]) -> [Group] {
        let order: [(String, String, [ItemKind], CardStyle)] = [
            ("movies", "电影", [.movie], .poster),
            ("series", "剧集", [.series], .poster),
            ("seasons", "季", [.season], .poster),
            ("episodes", "单集", [.episode], .wide),
            ("people", "人物", [.person], .poster),
            ("artists", "艺术家", [.musicArtist], .square),
            ("albums", "专辑", [.musicAlbum], .square),
            ("tracks", "歌曲", [.track], .square),
            ("live", "频道", [.liveChannel, .liveProgram, .recording], .square),
            ("collections", "合集", [.collection, .playlist, .folder], .poster),
            ("videos", "视频", [.video, .musicVideo], .wide),
        ]
        var used = Set<ItemKind>()
        var out: [Group] = []
        for (id, title, kinds, style) in order {
            used.formUnion(kinds)
            let list = items.filter { kinds.contains($0.kind) }
            if !list.isEmpty { out.append(Group(id: id, title: title, items: list, style: style)) }
        }
        let rest = items.filter { !used.contains($0.kind) }
        if !rest.isEmpty { out.append(Group(id: "other", title: "其他", items: rest, style: .poster)) }
        return out
    }
}

struct SearchView: View {
    @Bindable var app: AppState
    @State private var model = SearchModel()
    @Environment(\.dimens) private var dimens

    var body: some View {
        let q = app.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        Group {
            if q.isEmpty {
                EmptyStateView(symbol: "magnifyingglass", title: "搜索媒体库", detail: "输入片名、演员或歌曲 · ⌘K")
            } else if model.groups.isEmpty && (model.searching || model.term != q) {
                LoadingStateView("正在搜索…")
            } else if model.groups.isEmpty {
                VStack {
                    ForEach(model.errors, id: \.self) { ErrorBanner($0).padding(.horizontal, dimens.screenPadding) }
                    EmptyStateView(symbol: "magnifyingglass", title: "没有找到「\(q)」")
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: dimens.sectionSpacing + 6) {
                        HStack(spacing: 8) {
                            Text("「\(model.term)」的搜索结果")
                                .font(.system(size: FontSize.heading, weight: .semibold))
                                .foregroundStyle(Theme.secondaryText)
                            if model.searching { ProgressView().controlSize(.small) }
                        }
                        .padding(.horizontal, dimens.screenPadding)
                        ForEach(model.errors, id: \.self) { ErrorBanner($0).padding(.horizontal, dimens.screenPadding) }
                        ForEach(model.groups) { g in
                            ShelfRow("\(g.title) · \(g.items.count)") {
                                ForEach(g.items) { ItemCard(item: $0, style: g.style) }
                            }
                        }
                    }
                    .padding(.vertical, 16)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PageBackground())
        .task(id: "\(q)#\(app.refreshTick)") { await model.search(q) }
    }
}
