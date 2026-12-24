import AppKit
import SwiftUI

// Pages of downloaded modules. A module says what to show and in which order; fonts, colours and sizes are decided here,
// so its page fits the app in both appearances, and other platforms can draw the same description their own way.

public enum PageImage: Hashable, Sendable, Decodable {
    case site(URL)
    /// A work in the viewer's libraries, by the key the app gave the module.
    case work(String)

    private enum CodingKeys: String, CodingKey { case work }

    public init(from decoder: any Decoder) throws {
        if let keyed = try? decoder.container(keyedBy: CodingKeys.self) {
            self = .work(try keyed.decode(String.self, forKey: .work))
            return
        }
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let url = URL(string: text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not an address"))
        }
        self = .site(url)
    }
}

/// One piece of a page. The script's functions arrive as numbers.
public struct PagePart: Decodable, Sendable {
    /// Every `type` there is. The app leaves others out before it decodes a page, whatever their fields are.
    public static let types = ["column", "row", "spacer", "divider", "text", "duration", "poster", "button", "picker", "week",
                               "bars", "clock", "progress", "empty"]

    public struct Option: Decodable, Sendable { public var value: String; public var label: String }
    public struct Day: Decodable, Sendable {
        public var weekday: String
        public var day: Int
        public var dots: Int?
        public var today: Bool?
        public var past: Bool?
        public var onTap: Int?
    }

    public var type: String
    public var id: String?
    public var width: Double?
    public var grow: Bool?
    public var dim: Bool?
    public var label: String?
    public var onTap: Int?
    // column, row
    public var children: [PagePart]?
    public var gap: Double?
    public var align: String?
    // text
    public var text: String?
    public var style: String?
    public var tone: String?
    public var bold: Bool?
    public var lines: Int?
    // duration, progress, poster
    public var minutes: Double?
    public var value: Double?
    /// Also draws what is still missing, for something under way.
    public var track: Bool?
    public var image: PageImage?
    public var badge: String?
    // button, empty
    public var title: String?
    public var symbol: String?
    public var disabled: Bool?
    public var busy: Bool?
    // picker, week
    public var options: [Option]?
    public var selected: String?
    public var onChange: Int?
    public var days: [Day]?
    // bars, clock
    public var values: [Double?]?
    public var labels: [String]?
    public var height: Double?
    public var hours: [Double]?
    public var caption: String?

    /// What a script handed to `page.show`. Throws in words meant for the module's author.
    public static func decode(_ json: String) throws -> [PagePart] {
        guard json.utf8.count <= 1 << 20 else { throw PageError("页面内容超过 1 MB") }
        let data = Data(json.utf8), parts: [PagePart]
        do {
            parts = json.hasPrefix("[") ? try JSONDecoder().decode([PagePart].self, from: data)
                : [try JSONDecoder().decode(PagePart.self, from: data)]
        } catch let error as DecodingError {
            // No place given: a number that is no Int, or nested deeper than the parser goes.
            if case .dataCorrupted(let context) = error, context.codingPath.isEmpty {
                let page = try? JSONSerialization.jsonObject(with: data)
                throw page.flatMap { fraction(in: $0, "") }.map { PageError("页面描述写错了：\($0) 要是整数") } ?? PageError.depth
            }
            throw PageError(error, in: "页面描述")
        }
        var left = 3000
        for part in parts { try part.check(depth: 1, left: &left) }
        return parts
    }

    /// Where a page has a fraction, or far too large a number, in place of an Int.
    private static func fraction(in value: Any, _ place: String) -> String? {
        if let list = value as? [Any] {
            for (index, value) in list.enumerated() { if let found = fraction(in: value, place + "[\(index)]") { return found } }
        }
        for (key, value) in value as? [String: Any] ?? [:] {
            if ["lines", "day", "dots", "onTap", "onChange"].contains(key), let number = value as? Double, Int(exactly: number) == nil {
                return "\(place).\(key)"
            }
            if let found = fraction(in: value, "\(place).\(key)") { return found }
        }
        return nil
    }

    private func check(depth: Int, left: inout Int) throws {
        // In steps: Xcode 26.3 gives up on these sums as single expressions.
        let counts: [Int?] = [values?.count, labels?.count, hours?.count, days?.count, options?.count]
        left -= counts.reduce(1) { $0 + ($1 ?? 0) }
        guard left >= 0 else { throw PageError("页面零件超过 3000 个") }
        guard depth <= 20 else { throw PageError.depth }
        let own: [String?] = [id, text, label, title, caption, badge, symbol, selected]
        var words = own.compactMap(\.self)
        words += labels ?? []
        for day in days ?? [] { words.append(day.weekday) }
        for option in options ?? [] { words += [option.value, option.label] }
        guard words.allSatisfy({ $0.fits(500) }) else { throw PageError("单段文字超过 500 字") }
        // The product of two such numbers is still a size.
        let numbers: [(String, [Double?])] = [("width", [width]), ("gap", [gap]), ("height", [height]), ("minutes", [minutes]),
                                              ("value", [value]), ("values", values ?? []), ("hours", hours ?? []), ("lines", [lines.map(Double.init)]),
                                              ("day", (days ?? []).map { Double($0.day) }), ("dots", (days ?? []).map { $0.dots.map(Double.init) })]
        for (name, list) in numbers where !list.allSatisfy({ abs($0 ?? 0) <= 1e9 }) { throw PageError("页面描述写错了：.\(name) 的数字太大") }
        for child in children ?? [] { try child.check(depth: depth + 1, left: &left) }
    }
}

extension String {
    /// Marks that pile up on one letter count too: laying them out takes as long as letters do.
    func fits(_ limit: Int) -> Bool { unicodeScalars.count <= 4 * limit && count <= limit }
}

public struct PageError: LocalizedError {
    public let errorDescription: String?

    static let depth = PageError("页面零件嵌套超过 20 层")

    init(_ message: String) { errorDescription = message }

    init(_ error: DecodingError, in what: String) {
        let path: [any CodingKey] = switch error {
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context): context.codingPath
        case .keyNotFound(let key, let context): context.codingPath + [key]
        @unknown default: []
        }
        let place = path.map { key in key.intValue.map { "[\($0)]" } ?? "." + key.stringValue }.joined()
        errorDescription = "\(what)写错了：" + (place.isEmpty ? "要是一个对象或数组" : place)
    }
}

/// Pictures for a page, from the sites its module declared or from the libraries.
@MainActor public protocol PageArtwork: AnyObject, Sendable {
    /// Already decoded, so that a redraw doesn't flash.
    func cached(_ image: PageImage, width: CGFloat) -> NSImage?
    func load(_ image: PageImage, width: CGFloat) async -> NSImage?
}

private struct PageArtworkKey: EnvironmentKey {
    static let defaultValue: (any PageArtwork)? = nil
}

private struct PageAttemptKey: EnvironmentKey { static let defaultValue = 0 }

public extension EnvironmentValues {
    var pageArtwork: (any PageArtwork)? {
        get { self[PageArtworkKey.self] }
        set { self[PageArtworkKey.self] = newValue }
    }
    /// Grows when the viewer asks for the page again. Pictures that are still missing are then loaded once more.
    var pageAttempt: Int {
        get { self[PageAttemptKey.self] }
        set { self[PageAttemptKey.self] = newValue }
    }
}

// MARK: - Page

/// A request to bring a part into view. The token tells two requests for the same part apart.
public struct PageScroll: Equatable, Sendable {
    public var target: String
    public var token: Int
    public init(target: String, token: Int) { self.target = target; self.token = token }
}

public struct PageView: View {
    /// Left and right of the content, not part of `page.width`.
    public static let margin: CGFloat = 32

    private let parts: [PagePart]
    private let scroll: PageScroll?
    private let send: (Int, String?) -> Void

    public init(_ parts: [PagePart], scroll: PageScroll? = nil, send: @escaping (Int, String?) -> Void) {
        self.parts = parts; self.scroll = scroll; self.send = send
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                PageStack(parts, send: send)
            }
            // `initial`: the script may ask for it together with its first content.
            .onChange(of: scroll, initial: true) { _, scroll in
                guard let scroll else { return }
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(scroll.target, anchor: .top) }
            }
        }
    }
}

/// The page without its scroll view.
public struct PageStack: View {
    private let parts: [PagePart]
    private let send: (Int, String?) -> Void

    public init(_ parts: [PagePart], send: @escaping (Int, String?) -> Void) { self.parts = parts; self.send = send }

    public var body: some View {
        LazyVStack(alignment: .leading, spacing: 24) {
            ForEach(PageChild.list(parts)) { PagePartView(part: $0.part, send: send) }
        }
        .padding(.horizontal, PageView.margin)
        .padding(.top, 20)
        .padding(.bottom, 40)
    }
}

private struct PageChild: Identifiable {
    let id: String
    let part: PagePart

    static func list(_ parts: [PagePart]?) -> [PageChild] {
        var seen: Set<String> = []
        return (parts ?? []).enumerated().map { index, part in
            guard let id = part.id, seen.insert(id).inserted else { return PageChild(id: "#\(index)", part: part) }
            return PageChild(id: id, part: part)
        }
    }
}

private extension View {
    @ViewBuilder func named(_ label: String?) -> some View {
        if let label { accessibilityLabel(label).help(label) } else { self }
    }
}

private extension Double {
    func within(_ range: ClosedRange<Double>) -> CGFloat { CGFloat(min(max(self, range.lowerBound), range.upperBound)) }
}

// MARK: - Parts

private struct PagePartView: View {
    let part: PagePart
    let send: (Int, String?) -> Void

    var body: some View {
        if part.type == "spacer" {
            Spacer(minLength: 0)
        } else if let action = part.onTap, part.type != "button" {
            Button { send(action, nil) } label: { framed.contentShape(Rectangle()) }
                .buttonStyle(CardButtonStyle())
                .named(part.label)
        } else if let label = part.label, part.type != "button" {
            // What a chart or a picture shows can only be read from its label. Controls inside stay reachable.
            framed
                .accessibilityElement(children: ["column", "row", "picker", "week"].contains(part.type) ? .contain : .ignore)
                .accessibilityLabel(label)
        } else {
            framed
        }
    }

    private var framed: some View {
        content
            .frame(width: part.width.map { $0.within(8...1600) }, alignment: .topLeading)
            .frame(maxWidth: part.grow == true ? .infinity : nil, alignment: .topLeading)
            // A poster dims its picture alone, so that the badge stays readable.
            .opacity(part.dim == true && part.type != "poster" ? 0.45 : 1)
    }

    @ViewBuilder private var content: some View {
        switch part.type {
        case "column": VStack(alignment: horizontal, spacing: gap) { children }
        case "row": HStack(alignment: vertical, spacing: gap) { children }
        case "divider": ArohaHairline()
        case "text": words
        case "duration": PageDuration(minutes: part.minutes ?? 0, size: 60)
        case "poster": poster
        case "button": PageButton(part: part) { if let action = part.onTap { send(action, nil) } }
        case "picker": picker
        case "week": week
        case "bars": PageBars(values: part.values ?? [], labels: part.labels ?? [], height: (part.height ?? 132).within(40...320))
        case "clock": PageClock(hours: part.hours ?? [], text: part.text ?? "", caption: part.caption)
        case "progress": progress
        case "empty":
            // What the user can do about it goes right under the words.
            VStack(spacing: 10) {
                EmptyStateView(symbol: part.symbol ?? "tray", title: part.title ?? "", detail: part.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, part.children == nil ? 0 : -14)
                children
            }
            .frame(maxWidth: .infinity, minHeight: 280)
        default: EmptyView()
        }
    }

    private var children: some View {
        ForEach(PageChild.list(part.children)) { PagePartView(part: $0.part, send: send) }
    }

    private var gap: CGFloat { (part.gap ?? 8).within(0...80) }

    private var horizontal: HorizontalAlignment {
        switch part.align {
        case "center": .center
        case "end": .trailing
        default: .leading
        }
    }

    private var vertical: VerticalAlignment {
        switch part.align {
        case "top": .top
        case "bottom": .bottom
        case "baseline": .firstTextBaseline
        default: .center
        }
    }

    private var words: some View {
        let bold = part.bold == true
        let font: Font = switch part.style {
        case "number": .system(size: 40, weight: .semibold)
        case "heading": .system(size: 15, weight: .semibold)
        case "label": .system(size: 12.5, weight: bold ? .semibold : .medium)
        case "small": .system(size: 11.5, weight: bold ? .semibold : .regular)
        default: .system(size: 14, weight: bold ? .semibold : .regular)
        }
        let color = switch part.tone {
        case "secondary": Theme.secondaryText
        case "tertiary": Theme.tertiaryText
        default: Theme.onBackground
        }
        return Text(part.text ?? "")
            .font(font).monospacedDigit().tracking(part.style == "number" ? -1 : 0)
            .foregroundStyle(color)
            .lineLimit(part.lines.map { min(max($0, 1), 50) })
    }

    private var poster: some View {
        let width = (part.width ?? 138).within(16...480)
        return PagePicture(image: part.image, width: width, height: (width * 1.5).rounded(), radius: min(14, width * 0.18))
            .opacity(part.dim == true ? 0.45 : 1)
            .overlay(alignment: .bottomLeading) {
                if let badge = part.badge {
                    Text(badge)
                        .font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(.white).lineLimit(1)
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(.black.opacity(0.7), in: Capsule())
                        .padding(8)
                }
            }
    }

    private var picker: some View {
        ArohaSegmentedPicker(
            options: (part.options ?? []).map { ($0.value, $0.label) },
            selection: Binding(get: { part.selected ?? "" }, set: { value in
                if let action = part.onChange, value != part.selected { send(action, value) }
            }))
    }

    private var week: some View {
        HStack(spacing: 4) {
            ForEach(Array((part.days ?? []).enumerated()), id: \.offset) { _, day in
                Button { if let action = day.onTap { send(action, nil) } } label: { PageDay(day: day) }
                    .buttonStyle(CardButtonStyle())
                    .disabled(day.onTap == nil)
            }
        }
    }

    private var progress: some View {
        GeometryReader { space in
            Capsule().fill(Theme.onBackground.opacity(0.8)).frame(width: space.size.width * (part.value ?? 0).within(0...1))
        }
        .frame(height: 4)
        .background { if part.track == true { Capsule().fill(Theme.surfaceHighest) } }
    }
}

private struct PageDay: View {
    let day: PagePart.Day
    var body: some View {
        let today = day.today == true, past = day.past == true
        VStack(spacing: 5) {
            Text(day.weekday).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.tertiaryText)
            Text("\(day.day)")
                .font(.system(size: 16, weight: .semibold)).monospacedDigit()
                .foregroundStyle(today ? Theme.onAccent : past ? Theme.tertiaryText : Theme.onBackground)
                .frame(width: 34, height: 34)
                .background { if today { Circle().fill(Theme.accent) } }
            HStack(spacing: 3) {
                ForEach(0..<min(max(day.dots ?? 0, 0), 4), id: \.self) { _ in
                    Circle().fill(Theme.onBackground.opacity(past ? 0.22 : 0.55)).frame(width: 4, height: 4)
                }
            }
            .frame(height: 4)
        }
        .frame(width: 54)
        .contentShape(Rectangle())
    }
}

private struct PageButton: View {
    let part: PagePart
    let action: () -> Void

    var body: some View {
        control
            .disabled(part.disabled == true || part.busy == true)
            .opacity(part.disabled == true ? 0.35 : 1)
            .named(part.label ?? part.title)
    }

    @ViewBuilder private var control: some View {
        if part.style == "plain" || part.style == "more" {
            let more = part.style == "more"
            Button(action: action) {
                HStack(spacing: 5) {
                    if part.busy == true { ProgressView().controlSize(.mini) } else if !more, let symbol = part.symbol { Image(systemName: symbol) }
                    if let title = part.title { Text(title).monospacedDigit() }
                    if more { Image(systemName: part.symbol ?? "chevron.right").font(.system(size: 9, weight: .semibold)) }
                }
                .font(.system(size: more ? 12 : 13, weight: more ? .medium : .semibold))
                .foregroundStyle(more ? Theme.tertiaryText : Theme.secondaryText)
                .frame(minWidth: 24, minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(CardButtonStyle())
        } else {
            ArohaPill(part.title ?? "", symbol: part.symbol, action: action)
        }
    }
}

struct PagePicture: View {
    let image: PageImage?
    let width: CGFloat
    let height: CGFloat
    let radius: CGFloat

    @Environment(\.pageArtwork) private var artwork
    @Environment(\.pageAttempt) private var attempt
    @State private var loaded: (image: PageImage, picture: NSImage)?

    private struct Wanted: Equatable { let image: PageImage?; let attempt: Int }

    var body: some View {
        Theme.surfaceHigh
            .overlay {
                if let picture { Image(nsImage: picture).resizable().interpolation(.high).scaledToFill() }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .task(id: Wanted(image: image, attempt: attempt)) {
                guard let image, picture == nil, let found = await artwork?.load(image, width: width) else { return }
                loaded = (image, found)
            }
    }

    private var picture: NSImage? {
        guard let image else { return nil }
        return loaded?.image == image ? loaded?.picture : artwork?.cached(image, width: width)
    }
}

/// "31 小时 3 分" with quiet units.
struct PageDuration: View {
    let minutes: Double
    let size: CGFloat
    var color = Theme.onBackground

    var body: some View {
        let (hours, rest) = Self.split(minutes)
        HStack(alignment: .firstTextBaseline, spacing: size * 0.08) {
            if hours > 0 { number(hours); unit("小时") }
            if rest > 0 || hours == 0 { number(rest); unit("分") }
        }
        .fixedSize()
    }

    private static func split(_ minutes: Double) -> (Int, Int) {
        Int(minutes.within(0...1e7).rounded()).quotientAndRemainder(dividingBy: 60)
    }

    static func text(_ minutes: Double) -> String {
        let (hours, rest) = split(minutes)
        return hours == 0 ? "\(rest) 分" : rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分"
    }

    private func number(_ value: Int) -> some View {
        Text(verbatim: "\(value)").font(.system(size: size, weight: .semibold)).monospacedDigit().tracking(-size * 0.025).foregroundStyle(color)
    }
    private func unit(_ text: String) -> some View {
        Text(text).font(.system(size: size * 0.36, weight: .medium)).foregroundStyle(color.opacity(0.6)).padding(.trailing, size * 0.08)
    }
}

private struct PageBars: View {
    let values: [Double?]
    let labels: [String]
    let height: CGFloat

    var body: some View {
        let top = max(values.compactMap { $0 }.max() ?? 0, 1)
        let peak = values.firstIndex(of: top)
        HStack(alignment: .bottom, spacing: values.count > 12 ? 8 : 18) {
            ForEach(values.indices, id: \.self) { i in
                VStack(spacing: 8) {
                    Group {
                        if let value = values[i] {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(i == peak ? Theme.accent : Theme.surfaceHighest)
                                .frame(height: value <= 0 ? 3 : max(8, height * value / top))
                        } else {
                            RoundedRectangle(cornerRadius: 1.5).fill(Theme.surfaceHigh.opacity(0.6)).frame(height: 3)
                        }
                    }
                    .frame(maxWidth: 44)
                    .frame(height: height, alignment: .bottom)
                    Color.clear.frame(height: 12).overlay {
                        Text(i < labels.count ? labels[i] : "").font(.system(size: 10.5, weight: .medium)).monospacedDigit()
                            .foregroundStyle(Theme.tertiaryText).fixedSize()
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// 24 hours around a clock, midnight on top.
private struct PageClock: View {
    let hours: [Double]
    let text: String
    let caption: String?

    var body: some View {
        let top = max(hours.max() ?? 0, 1)
        ZStack {
            ForEach(0..<24, id: \.self) { hour in
                let share = hour < hours.count ? (hours[hour] / top).within(0...1) : 0
                let length = 5 + 44 * share
                Capsule()
                    .fill(share >= 0.6 ? Theme.accent : share > 0 ? Theme.tertiaryText.opacity(0.75) : Theme.surfaceHighest)
                    .frame(width: 8, height: length)
                    .offset(y: -(62 + length / 2))
                    .rotationEffect(.degrees(Double(hour) * 15 + 7.5))
            }
            ForEach([0, 6, 12, 18], id: \.self) { hour in
                Text(verbatim: "\(hour)").font(.system(size: 10.5, weight: .medium)).monospacedDigit().foregroundStyle(Theme.tertiaryText)
                    .offset(x: hour == 6 ? 126 : hour == 18 ? -126 : 0, y: hour == 0 ? -126 : hour == 12 ? 126 : 0)
            }
            VStack(spacing: 2) {
                Text(text).font(.system(size: 19, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.onBackground)
                if let caption { Text(caption).font(.system(size: 11)).foregroundStyle(Theme.tertiaryText) }
            }
        }
        .frame(width: 266, height: 266)
    }
}
