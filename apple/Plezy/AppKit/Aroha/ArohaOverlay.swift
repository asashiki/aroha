#if os(macOS)
import PlezyKit
import SwiftUI

/// Aroha's layers over the picture, under the controls: danmaku, the debug HUD, short messages and the
/// not-matched banner. Follows the playing item for the danmaku match.
struct ArohaVideoLayer: View {
    let playback: PlayerModel
    @State private var dm = ArohaDanmaku.shared
    @State private var episode: ArohaWatchedEpisode?

    var body: some View {
        ZStack {
            ArohaDanmakuLayer()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            VStack {
                HStack(alignment: .top) {
                    ArohaDebugHud().padding(.top, 56).padding(.leading, 20)
                    Spacer()
                }
                Spacer()
            }
            VStack {
                ArohaToast().padding(.top, 64)
                Spacer()
                ArohaDanmakuBanner().padding(.bottom, 150)
            }
            if dm.inlinePanel {
                ArohaDanmakuPanel()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        Button { dm.inlinePanel = false } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                            .buttonStyle(.plain)
                            .padding(8)
                    }
                    .shadow(radius: 20)
            }
        }
        .task(id: ObjectIdentifier(playback.playback)) {
            for await info in playback.playback.session.info {
                dm.play(Self.target(info: info, request: playback.playback.request))
                episode = ArohaWatchedEpisode(info: info)
            }
        }
        .task(id: episode) {
            // Bangumi: the episode marked 看过 once 90 % of it has played.
            guard let episode, ArohaBangumi.shared.token != nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                let c = ArohaPlayback.shared.clock()
                if c.duration > 60, c.position / c.duration >= 0.9 {
                    let line = await ArohaBangumi.shared.markWatched(seriesId: episode.seriesId, series: episode.series, original: nil,
                                                                     season: episode.season, episode: episode.episode, year: nil)
                    ArohaPlayerState.shared.show(line)
                    return
                }
            }
        }
        .onDisappear { dm.stop() }
    }

    struct ArohaWatchedEpisode: Hashable {
        let seriesId: String, series: String, season: Int, episode: Int
        init?(info: SessionInfo) {
            guard !info.trailer, !info.live, let item = info.item, item.kind == .episode, let sid = item.grandparentId,
                  let series = item.grandparentTitle, let ep = item.index?.intValue else { return nil }
            seriesId = sid; self.series = series; season = item.parentIndex?.intValue ?? 1; episode = ep
        }
    }

    static func target(info: SessionInfo, request: PlayRequest) -> DanmakuTarget? {
        guard !info.trailer, !info.live, let item = info.item else { return nil }
        let server = request.globalKey?.split(separator: ":").first.map(String.init) ?? ""
        switch item.kind {
        case .episode:
            guard let series = item.grandparentTitle, !series.isEmpty else { return nil }
            let season = item.parentIndex?.intValue ?? 1
            return DanmakuTarget(key: "\(server):\(item.grandparentId ?? series)#\(season)", series: series, original: nil,
                                 season: season, episode: item.index?.intValue, movie: false)
        case .movie:
            guard let title = item.title, !title.isEmpty else { return nil }
            return DanmakuTarget(key: "\(server):\(item.id)", series: title, original: item.originalTitle, season: 1,
                                 episode: nil, movie: true)
        default:
            return nil
        }
    }
}
#endif
