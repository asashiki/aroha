import SwiftUI

/// Aroha's own icons, on a 24-unit square and with one line width. The phone takes all of its icons for pages, modules and
/// the player from here, the Mac those SF Symbols has no distinct picture for.
public struct Glyph: View {
    public enum Kind: CaseIterable, Sendable {
        // Pages
        case home, library, modules, search, settings
        // Modules
        case danmaku, quality, watching, downloads, favorites, together
        // Player
        case back, subtitle, speed, more, previous, next, play, pause, window, lock, unlock, close, check, camera
        // Watching together
        case chat, send
        // Editing
        case sort, grip, layout, eye, eyeOff
    }

    private let kind: Kind
    private let size: CGFloat

    public init(_ kind: Kind, size: CGFloat = 18) {
        self.kind = kind
        self.size = size
    }

    public var body: some View {
        let unit = size / 24, drawing = Drawing.all[kind]!, line = StrokeStyle(lineWidth: 1.8 * unit, lineCap: .round, lineJoin: .round)
        ZStack {
            Scaled(path: drawing.lines).stroke(style: line)
            Scaled(path: drawing.solid).fill()
            Scaled(path: drawing.solid).stroke(style: line)
            Scaled(path: drawing.star).fill()
            Scaled(path: drawing.star).stroke(style: StrokeStyle(lineWidth: 0.6 * unit, lineCap: .round, lineJoin: .round))
            if kind == .danmaku { Text(verbatim: "弹").font(.system(size: 11.5 * unit, weight: .semibold)).fixedSize() }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private struct Scaled: Shape {
        let path: Path
        func path(in rect: CGRect) -> Path { path.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24)) }
    }
}

/// What an icon is made of, in the notation of SVG paths.
private struct Drawing: Sendable {
    /// Drawn as lines.
    var lines = Path()
    /// Filled, with the same line around it, which rounds its corners.
    var solid = Path()
    /// Filled, with a thin line around it.
    var star = Path()

    init(_ lines: String = "", boxes: [(CGRect, CGFloat)] = [], circles: [CGRect] = [], solid: String = "", solidBoxes: [(CGRect, CGFloat)] = [],
         dots: [CGRect] = [], star: String = "") {
        self.lines = Path(svg: lines)
        for (rect, radius) in boxes { self.lines.addRoundedRect(in: rect, cornerSize: CGSize(width: radius, height: radius)) }
        circles.forEach { self.lines.addEllipse(in: $0) }
        self.solid = Path(svg: solid)
        for (rect, radius) in solidBoxes { self.solid.addRoundedRect(in: rect, cornerSize: CGSize(width: radius, height: radius)) }
        dots.forEach { self.solid.addEllipse(in: $0) }
        self.star = Path(svg: star)
    }

    private static func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> (CGRect, CGFloat) {
        (CGRect(x: x, y: y, width: width, height: height), radius)
    }
    private static func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> CGRect {
        CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)
    }

    static let all = Dictionary(uniqueKeysWithValues: Glyph.Kind.allCases.map { ($0, drawing(of: $0)) })

    private static func drawing(of kind: Glyph.Kind) -> Drawing {
        switch kind {
        case .home: Drawing("M4 11l8-7 8 7v7a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2zM10 20v-5h4v5")
        case .library: Drawing("M6 6h12M8.5 3h7", boxes: [box(3.5, 9, 17, 11, 3)])
        case .modules:
            // The upper right one stands on its corner.
            Drawing("M18.2 3.8l2 2a1.7 1.7 0 0 1 0 2.4l-2 2a1.7 1.7 0 0 1-2.4 0l-2-2a1.7 1.7 0 0 1 0-2.4l2-2a1.7 1.7 0 0 1 2.4 0z",
                    boxes: [box(3.5, 3.5, 7, 7, 2), box(3.5, 13.5, 7, 7, 2), box(13.5, 13.5, 7, 7, 2)])
        case .search: Drawing("M15.5 15.5L20 20", circles: [circle(10.5, 10.5, 6.5)])
        case .settings: Drawing("M4 7h9M17 7h3M4 17h3M11 17h9", circles: [circle(15, 7, 2), circle(9, 17, 2)])
        case .danmaku: Drawing(boxes: [box(2.5, 4.5, 19, 15, 3.5)])
        case .quality:
            Drawing("M13 5H6a3 3 0 0 0-3 3v8a3 3 0 0 0 3 3h12a3 3 0 0 0 3-3v-4M3.5 16.5L8 12l4 4 2.5-2.5L19 18",
                    star: "M18.5 2.5l1 2.5 2.5 1-2.5 1-1 2.5-1-2.5-2.5-1 2.5-1z")
        case .watching: Drawing("M6.5 4.2h11", boxes: [box(3.5, 7.5, 17, 12.5, 3)], solid: "M10.6 11.3v5l4-2.5z")
        case .downloads: Drawing("M12 7.6v8M8.7 12.4l3.3 3.3 3.3-3.3", circles: [circle(12, 12, 8.5)])
        case .favorites: Drawing("M12 20s-8-4.7-8-10.4A4.4 4.4 0 0 1 12 7a4.4 4.4 0 0 1 8 2.6C20 15.3 12 20 12 20z")
        case .together: Drawing("M3 19c.4-3.4 2.8-5.2 6-5.2s5.6 1.8 6 5.2M15.6 5.6a3.1 3.1 0 0 1 0 5.9M17.8 14.2c1.8.7 2.9 2.3 3.2 4.8", circles: [circle(9, 8.5, 3.2)])
        case .chat: Drawing("M6.5 4.5h11a3 3 0 0 1 3 3v6.5a3 3 0 0 1-3 3h-6L7 20.5V17h-.5a3 3 0 0 1-3-3V7.5a3 3 0 0 1 3-3z")
        case .send: Drawing("M12 19.5V5M5.8 11.2L12 5l6.2 6.2")
        case .back: Drawing("M14.5 5.5L8 12l6.5 6.5")
        case .subtitle: Drawing("M6.5 15.5h6M15.5 15.5h2", boxes: [box(2.5, 4.5, 19, 15, 3.5)])
        case .speed: Drawing("M5.6 18.4a9 9 0 1 1 12.8 0M12 13l3.8-4.4", dots: [circle(12, 13, 1)])
        case .more: Drawing(dots: [circle(5.5, 12, 1), circle(12, 12, 1), circle(18.5, 12, 1)])
        case .previous: Drawing("M5.8 6.2v11.6", solid: "M18 6.6v10.8L9.4 12z")
        case .next: Drawing("M18.2 6.2v11.6", solid: "M6 6.6v10.8l8.6-5.4z")
        case .play: Drawing(solid: "M8 5.8v12.4L18 12z")
        case .pause: Drawing(solidBoxes: [box(7, 6, 2.6, 12, 0.8), box(14.4, 6, 2.6, 12, 0.8)])
        case .window: Drawing("M21.5 10V8A3.5 3.5 0 0 0 18 4.5H6A3.5 3.5 0 0 0 2.5 8v8A3.5 3.5 0 0 0 6 19.5h3.5", solidBoxes: [box(13.5, 14, 7.6, 5.4, 1.2)])
        case .lock: Drawing("M8 10.5V8a4 4 0 0 1 8 0v2.5", boxes: [box(5, 10.5, 14, 9.5, 2.8)])
        case .unlock: Drawing("M8 10.5V8a4 4 0 0 1 7.6-1.7", boxes: [box(5, 10.5, 14, 9.5, 2.8)])
        case .close: Drawing("M6.5 6.5l11 11M17.5 6.5l-11 11")
        case .check: Drawing("M5 12.5l4.5 4.5L19 7.5")
        case .camera:
            Drawing("M3.5 9.5a2.5 2.5 0 0 1 2.5-2.5h1.6L9.2 4.5h5.6L16.4 7H18a2.5 2.5 0 0 1 2.5 2.5V17a2.5 2.5 0 0 1-2.5 2.5H6A2.5 2.5 0 0 1 3.5 17z",
                    circles: [circle(12, 13, 3.4)])
        case .sort: Drawing("M8 5v14M4.5 15.5L8 19l3.5-3.5M16 19V5M12.5 8.5L16 5l3.5 3.5")
        case .grip: Drawing("M5 9h14M5 15h14")
        case .layout: Drawing("M4 15.5h16M4 20h10", boxes: [box(4, 4, 16, 7, 2.2)])
        case .eye: Drawing("M2.5 12s3.5-6.5 9.5-6.5 9.5 6.5 9.5 6.5-3.5 6.5-9.5 6.5S2.5 12 2.5 12z", circles: [circle(12, 12, 2.8)])
        case .eyeOff: Drawing("M2.5 12s3.5-6.5 9.5-6.5 9.5 6.5 9.5 6.5-3.5 6.5-9.5 6.5S2.5 12 2.5 12zM4.5 4.5l15 15", circles: [circle(12, 12, 2.8)])
        }
    }
}

private extension Path {
    /// Reads the path of an SVG. Its arcs have to be pieces of circles.
    init(svg: String) {
        self.init()
        var rest = Substring(svg), command: Character = "M", at = CGPoint.zero, first = CGPoint.zero, control = CGPoint.zero

        func skip() { while let next = rest.first, next == " " || next == "," { rest.removeFirst() } }
        func number() -> CGFloat {
            skip()
            var text = ""
            while let next = rest.first, next.isNumber || (next == "." && !text.contains(".")) || (next == "-" && text.isEmpty) {
                text.append(rest.removeFirst())
            }
            guard let value = Double(text) else { preconditionFailure("not a path: \(svg)") }
            return value
        }

        while true {
            skip()
            guard let next = rest.first else { return }
            if next.isLetter { command = rest.removeFirst() }
            let origin = command.isLowercase ? at : .zero
            func point() -> CGPoint {
                let x = number(), y = number()
                return CGPoint(x: origin.x + x, y: origin.y + y)
            }
            var bend: CGPoint?
            switch command {
            case "M", "m":
                at = point()
                first = at
                move(to: at)
                // Further pairs are lines.
                command = command == "M" ? "L" : "l"
            case "L", "l":
                at = point()
                addLine(to: at)
            case "H", "h":
                at.x = origin.x + number()
                addLine(to: at)
            case "V", "v":
                at.y = origin.y + number()
                addLine(to: at)
            case "C", "c", "S", "s":
                let isSmooth = command == "S" || command == "s"
                let one = isSmooth ? CGPoint(x: 2 * at.x - control.x, y: 2 * at.y - control.y) : point(), two = point()
                at = point()
                addCurve(to: at, control1: one, control2: two)
                bend = two
            case "A", "a":
                let radius = number()
                _ = (number(), number())
                let isLong = number() == 1, isForward = number() == 1, end = point()
                addArc(from: at, to: end, radius: radius, isLong: isLong, isForward: isForward)
                at = end
            case "Z", "z":
                closeSubpath()
                at = first
            default: preconditionFailure("not a path: \(svg)")
            }
            control = bend ?? at
        }
    }

    private mutating func addArc(from start: CGPoint, to end: CGPoint, radius: CGFloat, isLong: Bool, isForward: Bool) {
        let across = CGPoint(x: end.x - start.x, y: end.y - start.y), length = hypot(across.x, across.y)
        // One too small for the distance is a half circle.
        let radius = max(radius, length / 2), height = (radius * radius - length * length / 4).squareRoot() * (isLong == isForward ? -1 : 1)
        let center = CGPoint(x: (start.x + end.x) / 2 - across.y / length * height, y: (start.y + end.y) / 2 + across.x / length * height)
        addArc(center: center, radius: radius, startAngle: .radians(atan2(start.y - center.y, start.x - center.x)),
               endAngle: .radians(atan2(end.y - center.y, end.x - center.x)), clockwise: !isForward)
    }
}
