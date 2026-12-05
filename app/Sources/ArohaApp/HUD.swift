import AppKit
import SwiftUI
import ArohaKit

final class HUDModel: ObservableObject {
    @Published var snap = PerfSnapshot()
    var onRecipe: ((String) -> Void)?
    var onRife: (() -> Void)?
    @Published var detailed = false          // D: engineering rows (链路 / GPU / Pass / 余量)
}

/// Camera-OSD style frosted HUD. Tabular digits everywhere. Anchored top-left so it never covers subtitles.
struct HUDView: View {
    @ObservedObject var m: HUDModel

    var body: some View {
        let s = m.snap, p = s.pipeline, r = p.rife
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(s.media.title.isEmpty ? "—" : s.media.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 12)
                Text("\(tc(s.media.position)) / \(tc(s.media.duration))").font(Theme.mono(12)).foregroundStyle(Theme.dim)
                if s.media.paused { Image(systemName: "pause.fill").font(.system(size: 10)).foregroundStyle(Theme.amber) }
            }
            progress(s.media.position, s.media.duration)
            if p.compare { row("对比", "原画（未加画质档）· 按 C 返回", color: Theme.amber) }
            row("画质", (p.autoLabel.map { "自动 · \($0)" } ?? (Recipes.named(p.recipe)?.label ?? p.recipe)) + (p.anime4kNote != nil ? " · CNN 已自动关闭" : ""),
                color: Theme.text)
            rifeRow(r)
            if m.detailed || s.frames.delayed10s + s.frames.dropped10s > 0 {
                row("帧", "丢帧 \(s.frames.dropped) · 延迟帧 \(s.frames.delayed) · 近 10 秒 \(s.frames.delayed10s + s.frames.dropped10s)",
                    color: s.frames.delayed10s + s.frames.dropped10s > 0 ? Theme.bad : Theme.text)
            }
            if m.detailed {
                Divider().overlay(Theme.hairline)
                row("链路", "\(p.vo) · \(p.gpuContext) · \(p.hwdec.isEmpty ? "sw" : p.hwdec)")
                row("帧率", "输出 \(f(s.fps.output, 2)) fps · 显示 \(f(s.fps.display, 0)) Hz")
                row("GPU", "满频折算 \(pct(s.gpu.processFullClock)) · \(f(s.gpu.freqMHz, 0)) MHz · \(f(s.gpu.tempC, 1)) °C"
                    + (s.gpu.gpuW != nil ? " · \(f(s.gpu.gpuW, 1)) W" : ""))
                row("Pass", s.visible || !s.passes.isEmpty ? "合计 \(f(s.passTotalMs, 2)) ms · \(s.passes.count) 个" : "窗口不可见，无数据")
                if let h = s.headroom {
                    row("余量", "预测 U \(pct(h.predictedU)) \(h.level.rawValue) — \(h.message)",
                        color: h.level == .roomy ? Theme.ok : (h.level == .tight ? Theme.warn : Theme.bad))
                }
            }
            HStack(spacing: 6) {
                chip("0 自动", on: p.autoLabel != nil) { m.onRecipe?("auto") }
                ForEach(Array(Recipes.all.enumerated()), id: \.element.id) { i, rc in
                    chip("\(i + 1) \(["base": "底座", "restore-s": "S", "m5": "M5", "artcnn": "Art", "restore-l": "L", "restore-vl": "VL"][rc.id] ?? rc.label)", on: p.autoLabel == nil && p.recipe == rc.id) { m.onRecipe?(rc.id) }
                }
                Spacer(minLength: 6)
                chip("R 补帧", on: r.requested) { m.onRife?() }
            }.padding(.top, 2)
            Text("Space 暂停 · F 全屏 · ←→ 快退/快进 · 0–6 画质 · C 对比原画 · R 补帧 · D \(m.detailed ? "收起" : "详细")").font(.system(size: 10)).foregroundStyle(Theme.faint)
        }
        .foregroundStyle(Theme.text)
        .padding(.vertical, 18).padding(.horizontal, 20)
        .frame(width: 420, alignment: .leading)
    }

    @ViewBuilder func rifeRow(_ r: PerfSnapshot.Rife) -> some View {
        if r.requested || r.filterLoaded {
            if r.effective {
                row("补帧", "● \(f(m.snap.fps.container, 0)) → \(f(m.snap.fps.output, 0)) fps" + (m.detailed ? " · 合成率 \(pct(r.synthRatio)) · 每对原帧 \(f(r.msMean)) ms" : ""), color: Theme.ok)
            } else {
                row("补帧", "○ 未生效 — \(r.bypassReason ?? "等待首个合成帧")", color: Theme.warn)
            }
        } else {
            row("补帧", r.bypassReason.map { "关 — \($0)" } ?? "关", color: r.bypassReason == nil ? Theme.dim : Theme.warn)
        }
    }

    func row(_ k: String, _ v: String, color: Color = Theme.text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(k).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.amber.opacity(0.9)).frame(width: 40, alignment: .leading)
            Text(v).font(Theme.mono(11.5)).foregroundStyle(color).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    func chip(_ t: String, on: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(t).font(.system(size: 10.5, weight: on ? .semibold : .regular)).lineLimit(1).fixedSize()
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(on ? Theme.amber.opacity(0.22) : Color.white.opacity(0.06), in: Capsule())
                .overlay(Capsule().stroke(on ? Theme.amber.opacity(0.7) : Theme.hairline, lineWidth: 0.8))
                .foregroundStyle(on ? Theme.amber : Theme.text)
        }.buttonStyle(.plain)
    }

    func progress(_ pos: Double, _ dur: Double) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.10))
                Capsule().fill(Theme.amber).frame(width: dur > 0 ? g.size.width * min(1, pos / dur) : 0)
            }
        }.frame(height: 3).padding(.vertical, 4)
    }

    func f(_ v: Double?, _ d: Int = 1) -> String { v.map { String(format: "%.\(d)f", $0) } ?? "—" }
    func pct(_ v: Double?) -> String { v.map { String(format: "%.0f%%", $0 * 100) } ?? "—" }
    func tc(_ s: Double) -> String { let t = Int(max(0, s)); return String(format: "%02d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) }
}

/// Non-activating frosted panel attached to mpv's own Metal window with addChildWindow.
/// It never covers the whole video: macOS stops Metal presentation for fully occluded windows.
final class HUDPanel: NSPanel {
    let model = HUDModel()
    private weak var host: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private(set) var shown = false

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 452, height: 300),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        alphaValue = 0
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        let fx = NSVisualEffectView()
        fx.material = .hudWindow; fx.blendingMode = .behindWindow; fx.state = .active
        fx.wantsLayer = true; fx.layer?.cornerRadius = 16
        fx.layer?.borderWidth = 0.5; fx.layer?.borderColor = NSColor(white: 1, alpha: 0.10).cgColor
        let tint = NSView(); tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor(red: 0.082, green: 0.071, blue: 0.059, alpha: 0.52).cgColor   // artboard --glass
        tint.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(tint)
        NSLayoutConstraint.activate([tint.leadingAnchor.constraint(equalTo: fx.leadingAnchor), tint.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
                                     tint.topAnchor.constraint(equalTo: fx.topAnchor), tint.bottomAnchor.constraint(equalTo: fx.bottomAnchor)]); fx.layer?.masksToBounds = true
        fx.appearance = NSAppearance(named: .darkAqua)
        let hv = NSHostingView(rootView: HUDView(m: model))
        hv.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(hv)
        NSLayoutConstraint.activate([hv.leadingAnchor.constraint(equalTo: fx.leadingAnchor), hv.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
                                     hv.topAnchor.constraint(equalTo: fx.topAnchor), hv.bottomAnchor.constraint(equalTo: fx.bottomAnchor)])
        contentView = fx
    }

    override var canBecomeKey: Bool { false }

    func attach(to w: NSWindow) {
        guard host !== w else { return }
        detach()
        host = w
        let nc = NotificationCenter.default
        for n in [NSWindow.didResizeNotification, NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification, NSWindow.didMoveNotification] {
            observers.append(nc.addObserver(forName: n, object: w, queue: .main) { [weak self] _ in self?.layoutInHost() })
        }
        if shown { w.addChildWindow(self, ordered: .above); layoutInHost() }
    }

    func detach() {
        observers.forEach(NotificationCenter.default.removeObserver); observers.removeAll()
        host?.removeChildWindow(self)
        orderOut(nil)
        host = nil
    }

    func layoutInHost() {
        guard let w = host else { return }
        let size = contentView?.fittingSize ?? NSSize(width: 452, height: 300)
        let f = w.contentLayoutRect.offsetBy(dx: w.frame.minX, dy: w.frame.minY)
        let width = min(size.width, f.width * 0.6), height = min(size.height, f.height * 0.7)
        setFrame(NSRect(x: f.minX + 32, y: f.maxY - height - 32, width: width, height: height), display: true)
    }

    func setShown(_ v: Bool) {
        guard v != shown else { return }
        shown = v
        if v {
            guard let w = host else { return }
            w.addChildWindow(self, ordered: .above)
            layoutInHost()
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.3
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = v ? 1 : 0
        }, completionHandler: { [weak self] in
            guard let self, !self.shown else { return }
            self.host?.removeChildWindow(self)
            self.orderOut(nil)
        })
    }
}
