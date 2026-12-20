import ArohaDesign
import SwiftUI

/// Draw once per chapter. Only the small points of light use a repeating animation.
struct WinterSky: View {
  let chapter: Int
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var glow = false
  private var dusk: Bool { chapter == 1 || chapter == 4 }

  var body: some View {
    ZStack {
      Canvas { ctx, _ in
        let art = WinterArt(ctx: ctx)
        art.background(dusk)
        art.city(dusk)
        art.foreground()
      }
      ForEach(0..<6) { i in
        let points: [CGPoint] = [
          .init(x: 449, y: 75), .init(x: 531, y: 199), .init(x: 723, y: 96),
          .init(x: 787, y: 175), .init(x: 387, y: 313), .init(x: 609, y: 110),
        ]
        Image(systemName: "sparkle").font(.system(size: i % 2 == 0 ? 14 : 8))
          .foregroundStyle(Color(rgb: 0xFFE7BA))
          .opacity(glow == i.isMultiple(of: 2) ? 0.38 : 0.98)
          .animation(
            reduceMotion ? nil : .easeInOut(duration: 1.8 + Double(i) * 0.23).repeatForever(),
            value: glow
          )
          .position(points[i])
      }
      LinearGradient(
        colors: [Color(rgb: 0x070F27, opacity: 0.95), Color(rgb: 0x090F29, opacity: 0.68), .clear],
        startPoint: .leading, endPoint: UnitPoint(x: 0.70, y: 0.5))
      if (1...3).contains(chapter) {
        LinearGradient(
          colors: [Color(rgb: 0x0A112B, opacity: 0.15), Color(rgb: 0x0A112B, opacity: 0.82), .clear],
          startPoint: .leading, endPoint: UnitPoint(x: 0.77, y: 0.5))
          .mask(LinearGradient(colors: [.clear, .black, .black, .clear], startPoint: .top, endPoint: .bottom))
      }
      LinearGradient(
        colors: [.clear, Color(rgb: 0x050D20, opacity: 0.84)],
        startPoint: UnitPoint(x: 0.5, y: 0.79), endPoint: .bottom)
    }
    .frame(width: 840, height: 552)
    .onAppear { if !reduceMotion { glow = true } }
    .allowsHitTesting(false).accessibilityHidden(true)
  }
}

private struct WinterArt {
  var ctx: GraphicsContext
  func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
  func c(_ hex: UInt32, _ a: Double = 1) -> Color { Color(rgb: hex, opacity: a) }
  func grad(_ a: Color, _ b: Color, _ y: Double, _ end: Double) -> GraphicsContext.Shading {
    .linearGradient(Gradient(colors: [a, b]), startPoint: p(0, y), endPoint: p(0, end))
  }
  func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double = 0) -> Path {
    Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
  }
  func oval(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Path {
    Path(ellipseIn: CGRect(x: x, y: y, width: w, height: h))
  }
  func halo(_ x: Double, _ y: Double, _ r: Double, _ v: Color) {
    ctx.fill(
      oval(x - r, y - r, 2 * r, 2 * r),
      with: .radialGradient(
        Gradient(colors: [v, v.opacity(0)]), center: p(x, y), startRadius: 0, endRadius: r))
  }
  func poly(_ points: [CGPoint]) -> Path {
    var shape = Path()
    shape.addLines(points)
    shape.closeSubpath()
    return shape
  }
  func noise(_ i: Int) -> Double {
    let value = sin(19.31 * Double(i) + 0.4) * 13029.32
    return value - floor(value)
  }

  func background(_ dusk: Bool) {
    let sky: [Color] =
      dusk
      ? [c(0x151438), c(0x543664), c(0xEA857F), c(0xFFD293)]
      : [c(0x090F2C), c(0x192F60), c(0x41749C), c(0xEFABA2)]
    ctx.fill(
      rect(0, 0, 840, 552),
      with: .linearGradient(Gradient(colors: sky), startPoint: p(480, 0), endPoint: p(560, 356)))
    halo(698, 258, 310, c(dusk ? 0xFFAC8B : 0x69DFEF, 0.23))
    for i in 0..<310 {
      let x = noise(i) * 840
      let y = noise(i + 512) * 326
      let r = 0.4 + noise(1200 + i) * 1.6
      ctx.fill(oval(x, y, r, r), with: .color(c(0xFFF4D5, 0.2 + noise(1700 + i) * 0.75)))
    }
    let moonX = 671.0
    let moonY = 149.0
    halo(moonX, moonY, 112, c(0xFFE09C, 0.29))
    halo(moonX, moonY, 60, c(0xFFE09C, 0.33))
    ctx.fill(oval(moonX - 31, moonY - 31, 62, 62), with: grad(c(0xFFF9E3), c(0xFFDC9D), 118, 180))
    for i in 0..<14 {
      let y = 154 + noise(i + 815) * 112
      let x = 385 + noise(i + 50) * 492
      let w = 40 + noise(i + 51) * 121
      ctx.fill(
        poly([p(x - w, y + 6), p(x, y), p(x + w, y), p(x + 8, y + 3)]),
        with: .color(c(0xFFE5CC, 0.06 + 0.15 * noise(i + 33))))
    }
    let star = p(504, 136)
    ctx.fill(
      poly([star, p(654, 42), p(507, 137)]),
      with: .linearGradient(
        Gradient(colors: [c(0xFFEBBB), .clear]), startPoint: star, endPoint: p(654, 42)))
    halo(504, 136, 12, c(0xFFE1A2, 0.8))
    ctx.fill(oval(502, 134, 4, 4), with: .color(.white))
  }
  func city(_ dusk: Bool) {
    for i in 0..<3 {
      var ridge = [p(0, 552)]
      for j in 0...65 {
        let x = Double(j) * 14
        let y = 271 + Double(i) * 29 + sin(x / 88 + Double(i)) * 29 + noise(i * 60 + j) * 14
        ridge.append(p(x, y))
      }
      ridge.append(p(880, 552))
      ctx.fill(poly(ridge), with: .color(c([0x56678B, 0x343F6C, 0x232F56][i], 0.9)))
    }
    for i in 0..<130 {
      let x = noise(i + 220) * 840
      let y = 335 + noise(i + 185) * 122 + sin(x / 96) * 12
      let w = 9 + noise(i + 130) * 26
      ctx.fill(rect(x, y, w, 67), with: .color(c(i % 2 == 0 ? 0x2B385E : 0x1D2B4F)))
      ctx.fill(
        poly([p(x - 2, y), p(x + w / 2, y - 8), p(x + w + 2, y)]), with: .color(c(0x8299BF)))
      for j in 0..<5 where noise(i * 12 + j) > 0.28 {
        let xx = x + 3 + Double(j % 3) * (w - 6) / 3
        let yy = y + 4 + Double(j / 3) * 7
        ctx.fill(rect(xx, yy, 2.8, 3, 0.5), with: .color(c(j % 2 == 0 ? 0xFFCA85 : 0xFFAD75, 0.88)))
      }
    }
    // The last train follows the ridge.
    for i in 0..<7 {
      ctx.fill(rect(400 + Double(i) * 64, 341, 9, 78), with: .color(c(0x141E3A)))
    }
    ctx.fill(rect(396, 336, 444, 8), with: .color(c(0x111B37)))
    for i in 0..<3 {
      let x = 478 + Double(i) * 67
      ctx.fill(rect(x, 318, 65, 18, 3), with: .color(c(0xD0594D)))
      ctx.fill(rect(x + 1, 318, 63, 2.5, 1), with: .color(c(0xCDD6E1)))
      ctx.fill(rect(x, 321, 65, 9), with: .color(c(0x482F49)))
      for j in 0..<7 {
        let xx = x + 3 + Double(j) * 8.65
        ctx.fill(rect(xx, 322, 6, 6, 1), with: .color(c(j % 3 == 0 ? 0xFBC48D : 0xFFE7A9)))
        halo(xx, 325, 9, c(0xFFBA55, 0.3))
      }
    }
    halo(479, 330, 22, c(0xFFBA55, 0.5))
    ctx.fill(rect(476, 329, 5, 3, 1), with: .color(c(0xFFF5D5)))
  }

  func foreground() {
    var snow = Path()
    snow.move(to: p(0, 475))
    snow.addCurve(to: p(840, 422), control1: p(380, 525), control2: p(502, 410))
    snow.addLine(to: p(840, 552))
    snow.addLine(to: p(0, 552))
    snow.closeSubpath()
    ctx.fill(snow, with: grad(c(0xA9C8E1), c(0x293963), 423, 524))
    for i in 0..<100 {
      let x = 440 + noise(i + 42) * 400
      let y = 290 + noise(i + 995) * 215
      ctx.fill(oval(x, y, 2, 2), with: .color(.white.opacity(0.42)))
    }
    ctx.fill(oval(596, 429, 224, 25), with: .color(c(0x25325B, 0.55)))
    // The sprout, body, scarf and face echo the application icon.
    let ink = c(0x332439)
    var tuft = Path()
    tuft.move(to: p(709, 299))
    tuft.addCurve(to: p(687, 274), control1: p(704, 268), control2: p(685, 265))
    tuft.addQuadCurve(to: p(708, 299), control: p(689, 288))
    tuft.addCurve(to: p(737, 274), control1: p(723, 259), control2: p(739, 267))
    tuft.addQuadCurve(to: p(708, 299), control: p(736, 281))
    ctx.fill(tuft, with: .color(c(0xFFF4D6)))
    let body = grad(c(0xFFFBEC), c(0xFFBE72), 289, 426)
    ctx.fill(oval(630, 289, 159, 154), with: body)
    ctx.fill(oval(659, 413, 37, 29), with: .color(c(0xE58C4C)))
    ctx.fill(oval(732, 414, 37, 28), with: .color(c(0xE58C4C)))
    var tail = Path()
    tail.move(to: p(751, 376))
    tail.addCurve(to: p(839, 390), control1: p(795, 402), control2: p(818, 376))
    tail.addLine(to: p(832, 400))
    tail.addLine(to: p(839, 413))
    tail.addCurve(to: p(750, 409), control1: p(808, 397), control2: p(812, 430))
    ctx.fill(tail, with: .color(c(0xC14144)))
    ctx.fill(rect(622, 374, 172, 31, 15), with: grad(c(0xFF765B), c(0xBE3541), 375, 405))
    for (x, y) in [(661.0, 348.0), (723.0, 348.0)] {
      ctx.fill(oval(x, y, 11, 18), with: .color(ink))
      ctx.fill(oval(x + 2, y + 3, 4, 4), with: .color(.white))
    }
    ctx.fill(oval(692, 365, 9, 6), with: .color(ink))
    ctx.fill(oval(640, 363, 18, 9), with: .color(c(0xFF8D76, 0.9)))
    ctx.fill(oval(741, 363, 18, 9), with: .color(c(0xFF8D76, 0.9)))
    ctx.fill(oval(742, 390, 35, 37), with: body)
    // Copper television.
    let box = rect(570, 384, 109, 70, 14)
    halo(614, 413, 114, c(0xFFB754, 0.35))
    var antenna = Path()
    antenna.addLines([p(595, 365), p(615, 384), p(631, 361)])
    ctx.stroke(antenna, with: .color(ink), lineWidth: 3.8)
    ctx.fill(box, with: grad(c(0xD7814C), c(0x803D35), 384, 451))
    ctx.stroke(box, with: .color(c(0xFFC177)), lineWidth: 2)
    ctx.fill(rect(579, 393, 74, 52, 10), with: .color(ink))
    ctx.fill(rect(583, 397, 66, 44, 8), with: grad(c(0xFFF3AB), c(0xFFAC66), 397, 441))
    ctx.fill(poly([p(610, 410), p(610, 428), p(625, 419)]), with: .color(c(0xB2503F)))
    for y in [396.0, 410.0] { ctx.fill(oval(659, y, 11, 11), with: .color(ink)) }
    for y in [429.0, 433.0, 437.0] { ctx.fill(rect(659, y, 11, 2), with: .color(ink)) }
    ctx.fill(oval(650, 375, 27, 25), with: body)
  }
}
