import AppKit
import QuartzCore

enum Motion {
    /// Honour "Reduce motion" in System Settings › Accessibility › Display.
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// A critically damped spring from 0 to 1: quick to start, soft to land, no overshoot.
    static func spring(_ t: Double) -> Double {
        let x = t * 9
        return 1 - (1 + x) * exp(-x)
    }

    /// Fades layer-backed views with Core Animation.
    static func fade(_ views: [NSView], to alpha: CGFloat, duration: Double, completion: (() -> Void)? = nil) {
        guard duration > 0, !reduced else {
            views.forEach { $0.alphaValue = alpha }
            completion?()
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            views.forEach { $0.animator().alphaValue = alpha }
        }, completionHandler: completion)
    }

    static func fade(_ window: NSWindow, to alpha: CGFloat, duration: Double, completion: (() -> Void)? = nil) {
        guard duration > 0, !reduced else {
            window.alphaValue = alpha
            completion?()
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = alpha
        }, completionHandler: completion)
    }
}

/// Moves and resizes a window in step with the display (120 Hz on ProMotion screens) along a spring curve.
/// A new move starts from wherever the window is now and replaces the one in progress.
final class FrameAnimator: NSObject {
    private weak var window: NSWindow?
    private var link: CADisplayLink?
    private var from = NSRect.zero
    private var to = NSRect.zero
    private var start: CFTimeInterval = 0
    private var duration: CFTimeInterval = 0.4
    private var completion: (() -> Void)?

    var isRunning: Bool { link != nil }

    func move(_ window: NSWindow, to frame: NSRect, duration: Double, completion: (() -> Void)?) {
        self.window = window
        from = window.frame
        to = frame
        start = CACurrentMediaTime()
        self.duration = max(duration, 0.01)
        self.completion = completion
        guard link == nil else { return }
        guard let view = window.contentView else {
            finish()
            return
        }
        let link = view.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Changes where a running move ends, without restarting it (for a target that follows the pointer).
    func retarget(_ frame: NSRect) { to = frame }

    /// Stops where it is. The pending completion is dropped.
    func stop() {
        link?.invalidate()
        link = nil
        completion = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let window else { stop(); return }
        let t = min(1, (CACurrentMediaTime() - start) / duration)
        if t >= 1 {
            finish()
            return
        }
        let p = CGFloat(Motion.spring(t))
        let f = NSRect(x: from.minX + (to.minX - from.minX) * p,
                       y: from.minY + (to.minY - from.minY) * p,
                       width: from.width + (to.width - from.width) * p,
                       height: from.height + (to.height - from.height) * p)
        window.setFrame(f, display: true)
    }

    private func finish() {
        window?.setFrame(to, display: true)
        let done = completion
        stop()
        done?()
    }
}
