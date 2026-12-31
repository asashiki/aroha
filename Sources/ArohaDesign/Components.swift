import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Segmented control with a smooth spring-gliding pill (`matchedGeometryEffect`).
public struct ArohaSegments: View {
    let items: [String]
    @Binding var selection: Int
    @Namespace private var ns
    public init(items: [String], selection: Binding<Int>) { self.items = items; self._selection = selection }
    public var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, title in
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) { selection = i }
                } label: {
                    Text(title)
                        .font(.system(size: 12.5, weight: selection == i ? .semibold : .medium))
                        .foregroundStyle(selection == i ? Theme.onBackground : Theme.tertiaryText)
                        .padding(.horizontal, 13)
                        .frame(height: 26)
                        .background {
                            if selection == i {
                                RoundedRectangle(cornerRadius: Radius.button, style: .continuous)
                                    .fill(Theme.surface)
                                    .overlay(RoundedRectangle(cornerRadius: Radius.button, style: .continuous).strokeBorder(Theme.outline, lineWidth: 1))
                                    .shadow(color: Theme.shadow.opacity(0.08), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "seg", in: ns)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Theme.surfaceLow, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.small, style: .continuous).strokeBorder(Theme.outline, lineWidth: 1))
        .animation(.spring(response: 0.26, dampingFraction: 0.84), value: selection)
    }
}

/// Generic segmented picker with a smooth spring-gliding capsule (`matchedGeometryEffect`).
public struct ArohaSegmentedPicker<T: Hashable>: View {
    public let options: [(T, String)]
    @Binding public var selection: T
    public var frosted: Bool
    public var fullWidth: Bool
    @Namespace private var ns

    public init(
        options: [(T, String)],
        selection: Binding<T>,
        frosted: Bool = false,
        fullWidth: Bool = false
    ) {
        self.options = options
        self._selection = selection
        self.frosted = frosted
        self.fullWidth = fullWidth
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let isSelected = selection == option.0
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                        selection = option.0
                    }
                } label: {
                    Text(option.1)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(foregroundColor(selected: isSelected))
                        .lineLimit(1)
                        .padding(.horizontal, fullWidth ? 8 : 11)
                        .frame(maxWidth: fullWidth ? .infinity : nil)
                        .frame(height: 26)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: Radius.button, style: .continuous)
                                    .fill(frosted ? Theme.accentSoft : Theme.surface)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: Radius.button, style: .continuous)
                                            .strokeBorder(frosted ? Theme.accentBorder : Theme.outline, lineWidth: 1)
                                    )
                                    .shadow(color: Theme.shadow.opacity(frosted ? 0.16 : 0.08), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "arohaSegmentPill", in: ns)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            frosted ? Theme.Panel.ink.opacity(0.06) : Theme.surfaceLow,
            in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                .strokeBorder(frosted ? Theme.Panel.ink.opacity(0.10) : Theme.outline, lineWidth: 1)
        )
        .animation(.spring(response: 0.26, dampingFraction: 0.84), value: selection)
    }

    private func foregroundColor(selected: Bool) -> Color {
        if frosted {
            return selected ? Theme.accent : Theme.Panel.text.opacity(0.72)
        }
        return selected ? Theme.onBackground : Theme.tertiaryText
    }
}

/// Rounded, outlined group of rows.
public struct ArohaListBox<Content: View>: View {
    @ViewBuilder let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        VStack(spacing: 0) { content }
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Theme.outline, lineWidth: 1))
    }
}

public struct ArohaHairline: View {
    public init() {}
    public var body: some View { Rectangle().fill(Theme.divider).frame(height: 1) }
}

/// Outlined capsule button.
public struct ArohaPill: View {
    let title: String
    var symbol: String?
    let action: () -> Void
    public init(_ title: String, symbol: String? = nil, action: @escaping () -> Void) { self.title = title; self.symbol = symbol; self.action = action }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Theme.onBackground)
            .padding(.horizontal, 12).frame(height: 26)
            .background(Theme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.outline, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Filter chip.
public struct ArohaChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    public init(_ title: String, selected: Bool, action: @escaping () -> Void) { self.title = title; self.selected = selected; self.action = action }
    public var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.accent : Theme.tertiaryText)
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(selected ? Theme.accentSoft : Theme.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? Theme.accentBorder : Theme.outline, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Round icon button used on the detail page's action row (v1).
public struct CircleIconButton: View {
    let symbol: String
    let help: String
    var active: Bool
    let action: () -> Void
    public init(_ symbol: String, help: String, active: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol; self.help = help; self.active = active; self.action = action
    }
    public var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(active ? Theme.accent : Theme.onBackground)
                .frame(width: 30, height: 30)
                .background(Theme.onBackground.opacity(0.12), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(CardButtonStyle(circular: true))
        .help(help)
    }
}

/// Primary capsule (white on dark / black on light) — the detail page's play button.
public struct PrimaryCapsuleButton: View {
    let title: String
    let symbol: String
    var progress: Double?
    var busy: Bool
    let action: () -> Void
    public init(_ title: String, symbol: String = "play.fill", progress: Double? = nil, busy: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.progress = progress; self.busy = busy; self.action = action
    }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if busy { ProgressView().controlSize(.small).tint(Theme.onPrimary) } else { Image(systemName: symbol) }
                Text(title).lineLimit(1)
                if let progress {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.onPrimary.opacity(0.25))
                        Capsule().fill(Theme.onPrimary).frame(width: 36 * min(max(progress, 0), 1))
                    }
                    .frame(width: 36, height: 3)
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.onPrimary)
            .padding(.horizontal, 16)
            .frame(height: 30)
            .background(Theme.primary, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(CardButtonStyle())
    }
}

// MARK: - States

public struct LoadingStateView: View {
    var title: String?
    public init(_ title: String? = nil) { self.title = title }
    public var body: some View {
        VStack(spacing: 10) {
            ProgressView()
            if let title { Text(title).font(.callout).foregroundStyle(Theme.tertiaryText) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

public struct ErrorStateView: View {
    let message: String
    var retry: (() -> Void)?
    public init(_ message: String, retry: (() -> Void)? = nil) { self.message = message; self.retry = retry }
    public var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(Theme.tertiaryText)
            Text(message)
                .font(.callout)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if let retry { ArohaPill("重试", symbol: "arrow.clockwise", action: retry) }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

public struct EmptyStateView: View {
    let symbol: String
    let title: String
    var detail: String?
    public init(symbol: String, title: String, detail: String? = nil) { self.symbol = symbol; self.title = title; self.detail = detail }
    public var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 34, weight: .regular)).foregroundStyle(Theme.tertiaryText)
            Text(title).font(.headline).foregroundStyle(Theme.onBackground)
            if let detail {
                Text(detail).font(.callout).foregroundStyle(Theme.tertiaryText).multilineTextAlignment(.center).frame(maxWidth: 420)
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Inline error banner (stale content stays visible under it).
public struct ErrorBanner: View {
    let message: String
    let lineLimit: Int?
    var retry: (() -> Void)?
    public init(_ message: String, lineLimit: Int? = 2, retry: (() -> Void)? = nil) { self.message = message; self.lineLimit = lineLimit; self.retry = retry }
    public var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.error)
            Text(message).font(.callout).foregroundStyle(Theme.secondaryText).lineLimit(lineLimit)
            Spacer(minLength: 8)
            if let retry { ArohaPill("重试", symbol: "arrow.clockwise", action: retry) }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.outline))
    }
}

// MARK: - Toast

/// Frosted capsule at the window's bottom.
public struct ToastView: View {
    let message: String
    public init(_ message: String) { self.message = message }
    public var body: some View {
        Text(message)
            .font(.callout.weight(.medium))
            .foregroundStyle(Color(rgb: 0xF5F5F7))
            .lineLimit(3)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(Color(rgb: 0x111115, opacity: 0.74), in: Capsule())
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.11), lineWidth: 1))
            .environment(\.colorScheme, .dark)
            .shadow(color: .black.opacity(0.32), radius: 14, y: 6)
    }
}

// MARK: - Layout

/// Wrapping row layout (chips, badges).
public struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat
    public init(spacing: CGFloat = 8, lineSpacing: CGFloat = 8) { self.spacing = spacing; self.lineSpacing = lineSpacing }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(width: bounds.width, subviews: subviews)
        var placed = Set<Int>()
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for i in row.indices {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                placed.insert(i)
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
        for i in subviews.indices where !placed.contains(i) {
            subviews[i].place(at: bounds.origin, proposal: .zero)
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if size.width <= 0.5 && size.height <= 0.5 { continue }
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.indices.isEmpty { rows.append(row); row = Row() }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(i)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

/// Slim custom tickless slider (3pt rounded track, `Theme.accent` active fill, 11pt crisp circular knob).
public struct ArohaSlider: View {
    @Binding private var value: Double
    private let range: ClosedRange<Double>
    private let step: Double?

    @State private var isDragging = false
    @State private var isHovering = false

    private let trackHeight: CGFloat = 3
    private let knobSize: CGFloat = 11
    private static let trackFill = Color(light: Color.black.opacity(0.12), dark: Color.white.opacity(0.18))
    private static let thumbFill = Color.white

    public init(value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil) {
        self._value = value
        self.range = range
        self.step = step
    }

    private var fraction: Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        return (clamped - range.lowerBound) / span
    }

    public var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, knobSize)
            let usable = max(width - knobSize, 1)
            let knobCenter = knobSize / 2 + CGFloat(fraction) * usable

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Self.trackFill)
                    .frame(height: trackHeight)

                Capsule()
                    .fill(Theme.accent)
                    .frame(width: max(trackHeight, knobCenter), height: trackHeight)

                Circle()
                    .fill(Self.thumbFill)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.16), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
                    .frame(width: knobSize, height: knobSize)
                    .scaleEffect(isDragging ? 1.12 : (isHovering ? 1.06 : 1.0))
                    .offset(x: knobCenter - knobSize / 2)
                    .animation(.easeOut(duration: 0.12), value: isDragging)
                    .animation(.easeOut(duration: 0.12), value: isHovering)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        isDragging = true
                        update(for: gesture.location.x, width: width)
                    }
                    .onEnded { gesture in
                        update(for: gesture.location.x, width: width)
                        isDragging = false
                    }
            )
        }
        .frame(height: 20)
        .accessibilityElement()
        .accessibilityValue(Text("\(value, specifier: "%.2f")"))
        .accessibilityAdjustableAction { direction in
            let span = range.upperBound - range.lowerBound
            guard span > 0 else { return }
            let delta = step ?? (span / 20)
            switch direction {
            case .increment:
                value = snapped(value + delta)
            case .decrement:
                value = snapped(value - delta)
            @unknown default:
                break
            }
        }
    }

    private func update(for x: CGFloat, width: CGFloat) {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return }
        let usable = max(width - knobSize, 1)
        let frac = min(max((x - knobSize / 2) / usable, 0), 1)
        let raw = range.lowerBound + Double(frac) * span
        value = snapped(raw)
    }

    private func snapped(_ raw: Double) -> Double {
        let clamped = min(max(raw, range.lowerBound), range.upperBound)
        guard let step, step > 0 else { return clamped }
        let steps = ((clamped - range.lowerBound) / step).rounded()
        return min(max(range.lowerBound + steps * step, range.lowerBound), range.upperBound)
    }
}

/// Page heading in v1's style (large bold title + trailing accessories).
public struct PageHeading<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing
    public init(_ title: String, @ViewBuilder trailing: @escaping () -> Trailing) { self.title = title; self.trailing = trailing }
    public var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Text(title).font(.title.weight(.bold)).foregroundStyle(Theme.onBackground).lineLimit(1)
            Spacer(minLength: 12)
            trailing()
        }
    }
}

public extension PageHeading where Trailing == EmptyView {
    init(_ title: String) { self.init(title, trailing: { EmptyView() }) }
}

/// Search field in v1 Aroha style.
public struct ArohaSearchField: View {
    let prompt: String
    @Binding var text: String
    var busy: Bool
    var width: CGFloat?
    public init(_ prompt: String, text: Binding<String>, busy: Bool = false, width: CGFloat? = 210) {
        self.prompt = prompt; self._text = text; self.busy = busy; self.width = width
    }
    public var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.tertiaryText)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 12.5))
            if busy { ProgressView().controlSize(.mini) }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.tertiaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(width: width, height: 30)
        .frame(maxWidth: width == nil ? .infinity : nil)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.outline, lineWidth: 1))
    }
}
