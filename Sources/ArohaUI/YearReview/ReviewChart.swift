import SwiftUI
import ArohaDesign

/// A single year of wall-clock viewing time, grouped by month or local hour.
struct ReviewChart: View {
    let values: [Double]
    let hourly: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var entered = false
    @State private var hovered: Int?

    private let width: CGFloat = 480
    private let inset: CGFloat = 12
    private let cream = Color(rgb: 0xFFE7AC)
    private var step: CGFloat { (width - 2 * inset) / CGFloat(max(1, values.count)) }
    private func center(_ index: Int) -> CGFloat { inset + (CGFloat(index) + 0.5) * step }

    var body: some View {
        let peak = values.max() ?? 0
        let focus = hovered ?? (peak > 0 ? values.firstIndex(of: peak) : nil)
        ZStack(alignment: .topLeading) {
            ForEach(values.indices, id: \.self) { index in
                let seconds = values[index]
                let lit = focus == index
                let fraction = peak > 0 ? CGFloat(seconds / peak) : 0
                column(fraction: fraction, lit: lit)
                    .scaleEffect(x: 1, y: entered || reduceMotion ? 1 : 0, anchor: .bottom)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.46).delay(0.012 * Double(index)),
                               value: entered)
                    .frame(width: step, height: 84, alignment: .bottom)
                    .position(x: center(index), y: 64)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(period(index))
                    .accessibilityValue(duration(seconds))

                if hourly ? index.isMultiple(of: 4) || index == 23 : index.isMultiple(of: 3) || index == 11 {
                    Text(hourly ? String(format: "%02d:00", index) : "\(index + 1)月")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(lit ? cream : Color(rgb: 0xDDE6FF, opacity: 0.83))
                        .fixedSize()
                        .position(x: center(index), y: 121)
                        .accessibilityHidden(true)
                }
            }
            if let hovered, values.indices.contains(hovered) {
                Text("\(period(hovered))  ·  \(duration(values[hovered]))")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .foregroundStyle(cream)
                    .shadow(color: .black.opacity(0.6), radius: 3, y: 1)
                    .frame(width: 200)
                    .position(x: min(width - 100, max(100, center(hovered))), y: 9)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: width, height: 132)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                guard !values.isEmpty else { return }
                hovered = min(values.count - 1, max(0, Int((point.x - inset) / step)))
            case .ended:
                hovered = nil
            }
        }
        .onAppear { entered = true }
        .onDisappear { hovered = nil }
    }

    private func column(fraction: CGFloat, lit: Bool) -> some View {
        let top = lit ? cream : Color(rgb: 0xB8DFFF)
        let base = Color(rgb: lit ? 0xFFAC72 : 0x9785FF)
        let height = fraction > 0 ? max(5, 84 * fraction) : 2
        return RoundedRectangle(cornerRadius: hourly ? 2.5 : 4, style: .continuous)
            .fill(LinearGradient(colors: [top.opacity(lit ? 0.98 : 0.78), base.opacity(lit ? 0.64 : 0.39),
                                          base.opacity(lit ? 0.25 : 0.13)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .top) {
                Capsule()
                    .fill(lit ? Color(rgb: 0xFFF7D8) : top.opacity(fraction > 0 ? 0.85 : 0.48))
                    .frame(height: 2)
                    .shadow(color: top.opacity(lit ? 0.95 : 0.45), radius: lit ? 5 : 3)
            }
            .frame(width: step * (hourly ? 0.58 : 0.55), height: height)
            .shadow(color: top.opacity(lit ? 0.36 : 0.09), radius: lit ? 8 : 4)
    }

    private func period(_ index: Int) -> String {
        hourly ? String(format: "%02d:00–%02d:00", index, index + 1) : "\(index + 1)月"
    }

    private func duration(_ seconds: Double) -> String {
        if seconds == 0 { return "0 分钟" }
        if seconds < 60 { return "\(max(1, Int(seconds))) 秒" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) 分钟" }
        let remainder = minutes % 60
        return "\(minutes / 60) 小时" + (remainder == 0 ? "" : " \(remainder) 分")
    }
}
