import ArohaCore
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
                               "bars", "clock", "progress", "empty", "scale", "select", "switch"]

    public struct Option: Decodable, Sendable {
        public var value: String
        public var label: String
        /// In a `select`: listed, but not to be had.
        public var disabled: Bool?
    }
    public struct Day: Decodable, Sendable {
        public var weekday: String
        public var day: Int
        public var dots: Int?
        public var today: Bool?
        public var past: Bool?
        /// The one whose content is shown, where a page shows a single day.
        public var selected: Bool?
        public var onTap: Int?
    }

    public var type: String
    public var id: String?
    public var width: Double?
    public var grow: Bool?
    public var dim: Bool?
    public var label: String?
    /// At the start of a page: stays there while the rest scrolls.
    public var pinned: Bool?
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
    // picker, week, select
    public var options: [Option]?
    public var selected: String?
    public var onChange: Int?
    // switch
    public var on: Bool?
    public var days: [Day]?
    // bars, clock
    public var values: [Double?]?
    public var labels: [String]?
    public var height: Double?
    public var hours: [Double]?
    public var caption: String?
    // scale
    public var min: Double?
    public var max: Double?
    public var hints: [String]?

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
        let counts: [Int?] = [values?.count, labels?.count, hints?.count, hours?.count, days?.count, options?.count]
        left -= counts.reduce(1) { $0 + ($1 ?? 0) }
        guard left >= 0 else { throw PageError("页面零件超过 3000 个") }
        guard depth <= 20 else { throw PageError.depth }
        let own: [String?] = [id, text, label, title, caption, badge, symbol, selected]
        var words = own.compactMap(\.self)
        words += (labels ?? []) + (hints ?? [])
        for day in days ?? [] { words.append(day.weekday) }
        for option in options ?? [] { words += [option.value, option.label] }
        guard words.allSatisfy({ $0.fits(500) }) else { throw PageError("单段文字超过 500 字") }
        // The product of two such numbers is still a size.
        let numbers: [(String, [Double?])] = [("width", [width]), ("gap", [gap]), ("height", [height]), ("minutes", [minutes]),
                                              ("value", [value]), ("values", values ?? []), ("hours", hours ?? []), ("lines", [lines.map(Double.init)]),
                                              ("min", [min]), ("max", [max]),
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
    func cached(_ image: PageImage, width: CGFloat) -> PlatformImage?
    func load(_ image: PageImage, width: CGFloat) async -> PlatformImage?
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

public extension EnvironmentValues {
    /// Told how far a page of a module is scrolled.
    @Entry var pageScrolled: (@MainActor (Double) -> Void)?
}

// MARK: - Page

/// A request to bring a part into view. The token tells two requests for the same part apart.
public struct PageScroll: Equatable, Sendable {
    public var target: String
    public var token: Int
    public init(target: String, token: Int) { self.target = target; self.token = token }
}

public struct PageView: View {
    #if os(macOS)
    /// Left and right of the content, not part of `page.width`.
    public static let margin: CGFloat = 32
    /// The same on the home page.
    public static let shelfMargin = Dimens().screenPadding
    #else
    public static let margin: CGFloat = 20, shelfMargin: CGFloat = 20
    #endif

    private let parts: [PagePart]
    private let scroll: PageScroll?
    private let send: (Int, String?) -> Void
    @Environment(\.pageScrolled) private var scrolled

    public init(_ parts: [PagePart], scroll: PageScroll? = nil, send: @escaping (Int, String?) -> Void) {
        self.parts = parts; self.scroll = scroll; self.send = send
    }

    public var body: some View {
        let pinned = parts.prefix { $0.pinned == true }
        VStack(spacing: 0) {
            if !pinned.isEmpty {
                VStack(alignment: .leading, spacing: 16) { PageItems(Array(pinned), send: send) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Self.margin).padding(.top, 8).padding(.bottom, 16)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    PageStack(Array(parts.dropFirst(pinned.count)), top: pinned.isEmpty ? 20 : 0, send: send)
                        .onGeometryChange(for: Double.self) { -$0.frame(in: .scrollView).minY } action: { scrolled?($0) }
                }
                // `initial`: the script may ask for it together with its first content.
                .onChange(of: scroll, initial: true) { _, scroll in
                    guard let scroll else { return }
                    withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(scroll.target, anchor: .top) }
                }
            }
        }
    }
}

/// Parts in a small panel of the app's: no margins of their own, and a scroll view only when they need one.
public struct PagePanel: View {
    private let parts: [PagePart]
    private let send: (Int, String?) -> Void

    public init(_ parts: [PagePart], send: @escaping (Int, String?) -> Void) { self.parts = parts; self.send = send }

    public var body: some View {
        ViewThatFits(in: .vertical) {
            stack
            ScrollView { stack }
        }
        .frame(maxHeight: 320)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var stack: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(PageChild.list(parts)) { PagePartView(part: $0.part, send: send) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Parts alone, for a place of the app's that lays them out itself.
public struct PageItems: View {
    private let parts: [PagePart]
    private let send: (Int, String?) -> Void

    public init(_ parts: [PagePart], send: @escaping (Int, String?) -> Void) { self.parts = parts; self.send = send }

    public var body: some View { ForEach(PageChild.list(parts)) { PagePartView(part: $0.part, send: send) } }
}

/// The page without its scroll view.
public struct PageStack: View {
    private let parts: [PagePart]
    private let top: CGFloat
    private let send: (Int, String?) -> Void

    public init(_ parts: [PagePart], top: CGFloat = 20, send: @escaping (Int, String?) -> Void) { self.parts = parts; self.top = top; self.send = send }

    public var body: some View {
        LazyVStack(alignment: .leading, spacing: 24) {
            ForEach(PageChild.list(parts)) { PagePartView(part: $0.part, send: send) }
        }
        .padding(.horizontal, PageView.margin)
        .padding(.top, top)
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
        } else if let label = part.label, part.type == "text" {
            framed.named(label)
        } else if let label = part.label, part.type != "button" {
            // What a chart or a picture shows can only be read from its label. Controls inside stay reachable.
            framed
                .accessibilityElement(children: ["column", "row", "picker", "week", "select", "switch"].contains(part.type) ? .contain : .ignore)
                .accessibilityLabel(label)
        } else {
            // Or a spacer beside it takes half of the room: names shrink to dots, days move together.
            framed.layoutPriority(part.type == "picker" || part.type == "week" ? 1 : 0)
        }
    }

    private var framed: some View {
        // In a column wider than its content, `align` says where the content goes.
        let side = Alignment(horizontal: part.type == "column" ? horizontal : .leading, vertical: .top)
        return content
            .frame(width: part.width.map { $0.within(8...1600) }, alignment: side)
            .frame(maxWidth: part.grow == true ? .infinity : nil, alignment: side)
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
        case "select": choice
        case "switch": toggle
        case "week": week
        case "bars": PageBars(values: part.values ?? [], labels: part.labels ?? [], height: (part.height ?? 132).within(40...320))
        case "clock": PageClock(hours: part.hours ?? [], text: part.text ?? "", caption: part.caption)
        case "progress": progress
        case "scale": PageScale(values: (part.values ?? []).compactMap(\.self), labels: part.labels ?? [], hints: part.hints ?? [], from: part.min ?? 0, to: part.max ?? 1)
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

    @ViewBuilder private var words: some View {
        if part.style == "tag" {
            Text(part.text ?? "")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.onAccent).lineLimit(1).fixedSize()
                .padding(.horizontal, 7).frame(height: 20)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            plainWords
        }
    }

    private var plainWords: some View {
        let bold = part.bold == true
        let font: Font = switch part.style {
        case "number": .system(size: 40, weight: .semibold)
        case "title": .system(size: 22, weight: .semibold)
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
            .font(font).monospacedDigit().tracking(part.style == "number" ? -1 : part.style == "title" ? -0.4 : 0)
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
                        .font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.Artwork.ink).lineLimit(1)
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(Theme.Artwork.shade.opacity(0.7), in: Capsule())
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

    /// The title on the left, what it is set to on the right.
    private var choice: some View {
        let options = part.options ?? []
        return HStack(spacing: 12) {
            settingTitle
            Spacer(minLength: 0)
            Menu {
                ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                    Button {
                        if let action = part.onChange, option.value != part.selected { send(action, option.value) }
                    } label: {
                        if option.value == part.selected { Label(option.label, systemImage: "checkmark") } else { Text(option.label) }
                    }
                    .disabled(option.disabled == true)
                }
            } label: {
                HStack(spacing: 5) {
                    Text(options.first { $0.value == part.selected }?.label ?? "").lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.tertiaryText)
                }
                .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.onBackground)
                .padding(.horizontal, 10).frame(height: 28)
                .background(Theme.onBackground.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .layoutPriority(-1)
            .accessibilityLabel(part.title ?? "")
        }
        .frame(maxWidth: .infinity)
        .disabled(part.disabled == true)
        .opacity(part.disabled == true ? 0.45 : 1)
    }

    private var toggle: some View {
        HStack(spacing: 12) {
            settingTitle
            Spacer(minLength: 0)
            Toggle(part.title ?? "", isOn: Binding(get: { part.on == true }, set: { on in
                if let action = part.onChange { send(action, on ? "true" : "false") }
            }))
            #if os(macOS)
            .labelsHidden().toggleStyle(.switch).controlSize(.mini).tint(Theme.accent)
            #else
            .toggleStyle(SwitchStyle(isBare: true))
            #endif
        }
        .frame(maxWidth: .infinity, minHeight: 28)
        .disabled(part.disabled == true)
        .opacity(part.disabled == true ? 0.45 : 1)
    }

    private var settingTitle: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(part.title ?? "").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.onBackground).lineLimit(1)
            if let text = part.text { Text(text).font(.system(size: 11)).foregroundStyle(Theme.tertiaryText).lineLimit(2) }
        }
    }

    private var week: some View {
        let days = part.days ?? [], isChoice = days.contains { $0.selected == true }
        return HStack(spacing: 4) {
            ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                Button { if let action = day.onTap { send(action, nil) } } label: { PageDay(day: day, isChoice: isChoice) }
                    .buttonStyle(CardButtonStyle())
                    .disabled(day.onTap == nil)
                    .accessibilityAddTraits(day.selected == true ? .isSelected : [])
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
    /// One of the days is selected. That one stands out then, not today.
    let isChoice: Bool

    var body: some View {
        let isSelected = day.selected == true, today = day.today == true && !isChoice, past = day.past == true
        VStack(spacing: isChoice ? 3 : 5) {
            Text(day.weekday).font(.system(size: 11, weight: .medium)).foregroundStyle(isSelected ? Theme.onAccent.opacity(0.7) : Theme.tertiaryText)
            Text("\(day.day)")
                .font(.system(size: 16, weight: .semibold)).monospacedDigit()
                .foregroundStyle(today || isSelected ? Theme.onAccent : past ? Theme.tertiaryText : Theme.onBackground)
                .frame(width: 34, height: isChoice ? 24 : 34)
                .background { if today { Circle().fill(Theme.accent) } }
            HStack(spacing: 3) {
                ForEach(0..<min(max(day.dots ?? 0, 0), 4), id: \.self) { _ in
                    Circle().fill((isSelected ? Theme.onAccent : Theme.onBackground).opacity(past && !isSelected ? 0.22 : 0.55)).frame(width: 4, height: 4)
                }
            }
            .frame(height: 4)
        }
        .padding(.vertical, isChoice ? 8 : 0)
        .frame(minWidth: 34, idealWidth: 54, maxWidth: 54)
        .background { if isSelected { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accent) } }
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
    @State private var loaded: (image: PageImage, picture: PlatformImage)?

    private struct Wanted: Equatable { let image: PageImage?; let attempt: Int }

    var body: some View {
        Theme.surfaceHigh
            .overlay {
                if let picture { Image(platformImage: picture).resizable().interpolation(.high).scaledToFill() }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .task(id: Wanted(image: image, attempt: attempt)) {
                guard let image, picture == nil, let found = await artwork?.load(image, width: width) else { return }
                loaded = (image, found)
            }
    }

    private var picture: PlatformImage? {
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
        GeometryReader { space in
            // A month on a phone: bars, not hairlines.
            let spacing = min(values.count > 12 ? 8 : 18, space.size.width / CGFloat(max(values.count, 1)) * 0.35)
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(values.indices, id: \.self) { i in
                    VStack(spacing: 8) {
                        Group {
                            if let value = values[i] {
                                RoundedRectangle(cornerRadius: Radius.key, style: .continuous)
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
        .frame(height: height + 20)
    }
}

/// Values on a common line, and how far apart they are. The names of the lowest and the highest stand at its ends.
private struct PageScale: View {
    let values: [Double]
    let labels: [String]
    let hints: [String]
    let from: Double
    let to: Double

    private static let dot: CGFloat = 9

    var body: some View {
        let order = values.indices.sorted { values[$0] < values[$1] }
        VStack(spacing: 3) {
            GeometryReader { space in
                let room = max(space.size.width - Self.dot, 0)
                let places = order.map { to > from ? ((values[$0] - from) / (to - from)).within(0...1) * room : 0 }
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.surfaceHigh).frame(height: 2)
                    if let low = places.first, let high = places.last {
                        Capsule().fill(Theme.onBackground.opacity(0.8)).frame(width: high - low + Self.dot, height: 3).offset(x: low)
                    }
                    ForEach(places.indices, id: \.self) { index in
                        let isEnd = index == 0 || index == places.count - 1
                        Circle().fill(isEnd ? Theme.onBackground : Theme.background)
                            .overlay { if !isEnd { Circle().strokeBorder(Theme.onBackground, lineWidth: 2) } }
                            .frame(width: Self.dot, height: Self.dot)
                            .help(hints.count == values.count ? hints[order[index]] : "")
                            .offset(x: places[index])
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 12)
            if labels.count == values.count, let first = order.first, let last = order.last {
                ScaleEnds(low: position(first), high: position(last)) {
                    Text(labels[first]).lineLimit(1)
                    if last != first { Text(labels[last]).lineLimit(1) }
                }
                .font(.system(size: 11)).foregroundStyle(Theme.tertiaryText)
            }
        }
    }

    private func position(_ index: Int) -> CGFloat { to > from ? ((values[index] - from) / (to - from)).within(0...1) : 0 }
}

/// Two names under their places on a line, pushed apart where they would touch.
private struct ScaleEnds: Layout {
    let low: CGFloat
    let high: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let first = subviews.first else { return }
        let gap: CGFloat = 8, width = bounds.width
        let left = first.sizeThatFits(.unspecified).width, right = subviews.count > 1 ? subviews[1].sizeThatFits(.unspecified).width : 0
        var a = min(max(low * width - left / 2, 0), max(width - left, 0)), b = min(max(high * width - right / 2, 0), max(width - right, 0))
        if subviews.count > 1, a + left + gap > b {
            // Around the middle of the two, as far as the ends allow.
            a = min(max((a + left + b - gap) / 2 - left, 0), max(width - left - gap - right, 0))
            b = a + left + gap
        }
        first.place(at: CGPoint(x: bounds.minX + a, y: bounds.minY), proposal: .unspecified)
        if subviews.count > 1 { subviews[1].place(at: CGPoint(x: bounds.minX + b, y: bounds.minY), proposal: .unspecified) }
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
