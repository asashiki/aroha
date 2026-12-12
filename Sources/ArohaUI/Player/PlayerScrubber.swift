import SwiftUI
import ArohaCore
import ArohaPlayer

/// The timeline: played and buffered ranges, chapter ticks, hover time (with the chapter's title), drag to seek
/// (the seek is sent on release; the knob follows the drag meanwhile).
struct PlayerScrubber: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    @State private var hoverX: CGFloat?
    @State private var dragFraction: Double?

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let duration = max(model.duration, 0)
            let played = dragFraction ?? (duration > 0 ? min(model.position / duration, 1) : 0)
            let bufferedEnd = duration > 0 ? min((model.position + model.buffered) / duration, 1) : 0
            let active = hoverX != nil || dragFraction != nil
            let barHeight: CGFloat = active ? 6 : 4
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.2))
                    .frame(height: barHeight)
                Capsule().fill(.white.opacity(0.35))
                    .frame(width: width * bufferedEnd, height: barHeight)
                Capsule().fill(.white)
                    .frame(width: max(width * played, barHeight), height: barHeight)
                // Chapter ticks: gaps in the bar.
                ForEach(Array(model.chapters.enumerated()), id: \.offset) { _, chapter in
                    if duration > 0, chapter.start > 0.5, chapter.start < duration - 0.5 {
                        Rectangle().fill(.black.opacity(0.65))
                            .frame(width: 2, height: barHeight)
                            .offset(x: width * chapter.start / duration - 1)
                    }
                }
                if active {
                    Circle().fill(.white)
                        .frame(width: 12, height: 12)
                        .shadow(color: .black.opacity(0.3), radius: 2)
                        .offset(x: width * played - 6)
                }
                if let x = hoverX ?? dragFraction.map({ CGFloat($0) * width }), duration > 0 {
                    let time = Double(x / width) * duration
                    PlayerScrubBubble(time: time, chapter: chapterTitle(at: time))
                        .fixedSize()
                        .position(x: min(max(x, 44), width - 44), y: proxy.size.height / 2 - 24)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p):
                    hoverX = min(max(p.x, 0), width)
                    chrome.activity()
                case .ended:
                    hoverX = nil
                }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    dragFraction = Double(min(max(value.location.x / width, 0), 1))
                    chrome.activity()
                }
                .onEnded { value in
                    let fraction = Double(min(max(value.location.x / width, 0), 1))
                    if duration > 0 { model.seek(to: fraction * duration) }
                    dragFraction = nil
                    chrome.activity()
                })
            .animation(.easeOut(duration: 0.12), value: active)
        }
    }

    private func chapterTitle(at time: Double) -> String? {
        model.chapters.last { $0.start <= time }?.title
    }
}

private struct PlayerScrubBubble: View {
    let time: Double
    let chapter: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(PlayerFormat.time(time)).monospacedDigit()
            if let chapter, !chapter.isEmpty {
                Text(chapter).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
