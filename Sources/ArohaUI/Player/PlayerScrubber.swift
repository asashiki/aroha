import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPlayer

/// Full-width timeline scrubber: buffered range, theme-accent played bar (crisp white in monochrome default),
/// chapter ticks, clean circular knob, and a frosted timecode bubble floating cleanly above the track.
struct PlayerScrubber: View {
    let model: PlayerModel
    let chrome: PlayerChrome
    @State private var hoverX: CGFloat?
    @State private var dragFraction: Double?

    var body: some View {
        let _ = ThemeState.shared.accent
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let duration = max(model.duration, 0)
            let played = dragFraction ?? (duration > 0 ? min(max(model.position / duration, 0), 1) : 0)
            let bufferedEnd = duration > 0 ? min(max((model.position + model.buffered) / duration, 0), 1) : 0
            let active = hoverX != nil || dragFraction != nil
            let barHeight: CGFloat = active ? 5 : 3.5
            let knobSize: CGFloat = 11
            let knobX = min(max(width * played - knobSize / 2, 0), max(width - knobSize, 0))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.18))
                    .frame(height: barHeight)
                Capsule()
                    .fill(.white.opacity(0.32))
                    .frame(width: width * bufferedEnd, height: barHeight)
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: max(width * played, played > 0 ? barHeight : 0), height: barHeight)

                // Chapter ticks: crisp hairline gaps in the track.
                ForEach(Array(model.chapters.enumerated()), id: \.offset) { _, chapter in
                    if duration > 0, chapter.start > 0.5, chapter.start < duration - 0.5 {
                        Rectangle()
                            .fill(Color(rgb: 0x0F0F12, opacity: 0.72))
                            .frame(width: 2, height: barHeight)
                            .offset(x: width * chapter.start / duration - 1)
                    }
                }

                if active {
                    Circle()
                        .fill(Color(rgb: 0xF5F5F7))
                        .frame(width: knobSize, height: knobSize)
                        .shadow(color: .black.opacity(0.42), radius: 3, y: 1)
                        .offset(x: knobX)
                }

                if let x = hoverX ?? dragFraction.map({ CGFloat($0) * width }), duration > 0 {
                    let time = Double(x / width) * duration
                    PlayerScrubBubble(time: time, chapter: chapterTitle(at: time))
                        .fixedSize()
                        .position(x: min(max(x, 48), max(width - 48, 48)), y: -18)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p):
                    hoverX = min(max(p.x, 0), width)
                    chrome.checkPointerMoved()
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
                Text(chapter)
                    .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.72))
                    .lineLimit(1)
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Color(rgb: 0xF5F5F7))
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .frostedPanel(cornerRadius: 8)
    }
}
