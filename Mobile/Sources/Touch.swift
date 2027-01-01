import ArohaCore
import SwiftUI
import UIKit

/// Touches that SwiftUI's own gestures can't tell apart from the scrolling around them. Lies over what it is for, and is
/// not seen by VoiceOver, which needs an action of its own there.
struct TouchArea: UIViewRepresentable {
    enum Phase { case began, moved, ended, cancelled }
    /// Places are in the window.
    struct Drag { let phase: Phase, at: CGPoint, moved: CGSize, speed: CGSize }

    /// How long a finger rests until it holds something. With 0 it takes hold at once, before anything scrolls.
    var delay = 0.32
    var tap: ((CGPoint) -> Void)?
    var hold: ((Phase, CGPoint) -> Void)?
    var drag: ((Drag) -> Void)?
    /// Whether a drag that begins with this speed is for this view. What lies around it takes the others.
    var mayDrag: (CGSize) -> Bool = { _ in true }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(), target = context.coordinator
        if tap != nil { view.addGestureRecognizer(UITapGestureRecognizer(target: target, action: #selector(Coordinator.tapped))) }
        if hold != nil {
            let hold = UILongPressGestureRecognizer(target: target, action: #selector(Coordinator.held))
            hold.minimumPressDuration = delay
            view.addGestureRecognizer(hold)
        }
        if drag != nil {
            view.addGestureRecognizer(target.pan())
        }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.parent = self }

    @MainActor
    class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: TouchArea
        init(_ parent: TouchArea) { self.parent = parent }

        func pan() -> UIPanGestureRecognizer {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            return pan
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else {
                Log.debug("touch", "\(type(of: recognizer)) may begin")
                return true
            }
            let speed = pan.velocity(in: pan.view?.window), moved = pan.translation(in: pan.view?.window)
            let may = parent.mayDrag(CGSize(width: speed.x, height: speed.y))
            Log.debug("touch", "pan on \(type(of: pan.view)) may begin: \(may), speed \(speed), moved \(moved)")
            return may
        }

        private func phase(_ recognizer: UIGestureRecognizer) -> Phase? {
            switch recognizer.state {
            case .began: .began
            case .changed: .moved
            case .ended: .ended
            case .cancelled, .failed: .cancelled
            default: nil
            }
        }

        // The window by name: with nil, places are those of the upright phone, also while a film lies on its side.
        @objc func tapped(_ recognizer: UITapGestureRecognizer) { parent.tap?(recognizer.location(in: recognizer.view?.window)) }

        @objc func held(_ recognizer: UILongPressGestureRecognizer) {
            if let phase = phase(recognizer) {
                if phase != .moved { Log.debug("touch", "hold \(phase)") }
                parent.hold?(phase, recognizer.location(in: recognizer.view?.window))
            }
        }

        @objc func dragged(_ pan: UIPanGestureRecognizer) {
            guard let phase = phase(pan) else { return }
            let window = pan.view?.window, moved = pan.translation(in: window), speed = pan.velocity(in: window)
            Log.debug("touch", "pan on \(type(of: pan.view)) \(phase), speed \(speed), moved \(moved)")
            parent.drag?(Drag(phase: phase, at: pan.location(in: window), moved: CGSize(width: moved.x, height: moved.y),
                              speed: CGSize(width: speed.x, height: speed.y)))
        }
    }
}

/// Drags on the scroll view it lies in, as a background of the content, that are for something else than scrolling. The
/// scroll view waits until it is clear whose a drag is.
struct ScrollPull: UIViewRepresentable {
    /// With the speed at the beginning, and whether the content is at its top.
    let begins: (CGSize, Bool) -> Bool
    let drag: (TouchArea.Drag) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(TouchArea(drag: drag)) }
    func makeUIView(context: Context) -> Finder { Finder(context.coordinator) }
    func updateUIView(_ view: Finder, context: Context) {
        context.coordinator.parent = TouchArea(drag: drag, mayDrag: { [weak view] speed in
            guard let scroll = view?.scroll else { return false }
            return begins(speed, scroll.contentOffset.y <= 0.5 - scroll.adjustedContentInset.top)
        })
    }

    typealias Coordinator = TouchArea.Coordinator

    final class Finder: UIView {
        private let pan: UIPanGestureRecognizer
        private(set) weak var scroll: UIScrollView?

        init(_ coordinator: Coordinator) {
            pan = coordinator.pan()
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            var above = superview
            while let view = above, !(view is UIScrollView) { above = view.superview }
            let found = window == nil ? nil : above as? UIScrollView
            guard found !== scroll else { return }
            scroll?.removeGestureRecognizer(pan)
            scroll = found
            found?.addGestureRecognizer(pan)
            found?.panGestureRecognizer.require(toFail: pan)
        }
    }
}
