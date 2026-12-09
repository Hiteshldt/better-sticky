import AppKit

/// A panel that never takes the keyboard, so the note keeps its cursor and selection while the bar is clicked.
private final class BarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// A small button in the format bar. It works on the first click, even though the bar is never the key window.
private final class BarButton: NSView {
    var onPress: (() -> Void)?
    var active = false { didSet { if oldValue != active { needsDisplay = true } } }
    private let symbol: NSImage?
    private var hovering = false { didSet { needsDisplay = true } }

    init(symbol name: String, tip: String) {
        symbol = NSImage(systemSymbolName: name, accessibilityDescription: tip)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        super.init(frame: NSRect(x: 0, y: 0, width: 26, height: 26))
        toolTip = tip
        setAccessibilityRole(.button)
        setAccessibilityLabel(tip)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        if active || hovering {
            (active ? NSColor.controlAccentColor.withAlphaComponent(0.22) : NSColor.labelColor.withAlphaComponent(0.08)).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6).fill()
        }
        guard let symbol else { return }
        let tinted = NSImage(size: symbol.size, flipped: false) { rect in
            symbol.draw(in: rect)
            (self.active ? NSColor.controlAccentColor : NSColor.labelColor).set()
            rect.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: NSRect(x: (bounds.width - symbol.size.width) / 2, y: (bounds.height - symbol.size.height) / 2,
                               width: symbol.size.width, height: symbol.size.height))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress?() }
    }
}

/// A colour dot in the format bar. `nil` is the note's normal text colour.
private final class ColorDot: NSView {
    let color: TextColor?
    var onPress: (() -> Void)?
    var selected = false { didSet { if oldValue != selected { needsDisplay = true } } }

    init(_ color: TextColor?) {
        self.color = color
        super.init(frame: NSRect(x: 0, y: 0, width: 20, height: 26))
        toolTip = color?.name ?? "Normal colour"
        setAccessibilityRole(.button)
        setAccessibilityLabel(toolTip)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        let d: CGFloat = 13
        let r = NSRect(x: (bounds.width - d) / 2, y: (bounds.height - d) / 2, width: d, height: d)
        (color?.nsColor ?? .labelColor).setFill()
        NSBezierPath(ovalIn: r).fill()
        if selected {
            let ring = NSBezierPath(ovalIn: r.insetBy(dx: -3, dy: -3))
            ring.lineWidth = 1.5
            NSColor.labelColor.withAlphaComponent(0.6).setStroke()
            ring.stroke()
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress?() }
    }
}

/// The little bar that appears above selected text: size, bold, italic, underline, strikethrough and colour.
final class FormatBar {
    private weak var textView: NoteTextView?
    private var panel: BarPanel?
    private(set) var shown = false
    var frame: NSRect? { shown ? panel?.frame : nil }
    private var pending: DispatchWorkItem?

    private let smaller = BarButton(symbol: "textformat.size.smaller", tip: "Smaller (⌘−)")
    private let bigger = BarButton(symbol: "textformat.size.larger", tip: "Bigger (⌘+)")
    private let bold = BarButton(symbol: "bold", tip: "Bold (⌘B)")
    private let italic = BarButton(symbol: "italic", tip: "Italic (⌘I)")
    private let underline = BarButton(symbol: "underline", tip: "Underline (⌘U)")
    private let strike = BarButton(symbol: "strikethrough", tip: "Strikethrough (⇧⌘X)")
    private let dots: [ColorDot] = ([nil] + TextColor.allCases.map(Optional.some)).map(ColorDot.init)

    init(textView: NoteTextView) {
        self.textView = textView
        smaller.onPress = { [weak self] in self?.textView?.stepSize(-1); self?.refresh() }
        bigger.onPress = { [weak self] in self?.textView?.stepSize(1); self?.refresh() }
        bold.onPress = { [weak self] in self?.textView?.toggle(.bold); self?.refresh() }
        italic.onPress = { [weak self] in self?.textView?.toggle(.italic); self?.refresh() }
        underline.onPress = { [weak self] in self?.textView?.toggle(.underline); self?.refresh() }
        strike.onPress = { [weak self] in self?.textView?.toggle(.strike); self?.refresh() }
        for dot in dots {
            dot.onPress = { [weak self, weak dot] in self?.textView?.setTextColor(dot?.color); self?.refresh() }
        }
    }

    /// Call whenever the selection may have changed. The bar shows for a selection once the mouse is up.
    func update() {
        pending?.cancel()
        guard Prefs.shared.showFormatBar, let textView, let window = textView.window, window.isKeyWindow, window.isVisible,
              textView.selectedRange().length > 0 else {
            hide()
            return
        }
        if NSEvent.pressedMouseButtons & 1 != 0 {
            // Still dragging out a selection: wait for the mouse to come up (the text view says when).
            hide()
            return
        }
        if shown {
            place()
            refresh()
            return
        }
        // A short pause, so quick clicks and shift-arrow presses don't flash the bar.
        let work = DispatchWorkItem { [weak self] in self?.present() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func hide() {
        pending?.cancel()
        guard shown, let panel else { return }
        shown = false
        Motion.fade(panel, to: 0, duration: 0.1) { [weak self] in
            guard let self, !self.shown else { return }
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
    }

    func close() {
        pending?.cancel()
        shown = false
        if let panel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            panel.close()
        }
        panel = nil
    }

    /// The bar's own view, for rendering screenshots.
    var contentView: NSView? { panel?.contentView }

    /// `force` shows it even when the note doesn't have the keyboard (for screenshots).
    func present(force: Bool = false) {
        guard let textView, let parent = textView.window, force || parent.isKeyWindow, textView.selectedRange().length > 0 else { return }
        let panel = self.panel ?? make()
        panel.level = parent.level
        panel.sharingType = parent.sharingType
        panel.appearance = parent.appearance
        refresh()
        place()
        if panel.parent !== parent {
            panel.parent?.removeChildWindow(panel)
            parent.addChildWindow(panel, ordered: .above)
        }
        shown = true
        panel.alphaValue = 0
        panel.orderFront(nil)
        Motion.fade(panel, to: 1, duration: 0.12)
    }

    /// Centred above the first line of the selection, or under it when there's no room above.
    private func place() {
        guard let panel, let textView else { return }
        let sel = textView.selectedRange()
        let line = textView.firstRect(forCharacterRange: NSRange(location: sel.location, length: sel.length), actualRange: nil)
        guard !line.isEmpty || line.origin != .zero else { return }
        let size = panel.frame.size
        let screen = (NSScreen.screens.first { $0.frame.contains(line.origin) } ?? textView.window?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        var x = line.midX - size.width / 2
        var y = line.maxY + 6
        if y + size.height > screen.maxY { y = line.minY - size.height - 6 }
        x = min(max(x, screen.minX + 4), screen.maxX - size.width - 4)
        y = min(max(y, screen.minY + 4), screen.maxY - size.height)
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
    }

    private func refresh() {
        guard let textView else { return }
        let style = textView.selectionStyle
        bold.active = style.bold
        italic.active = style.italic
        underline.active = style.underline
        strike.active = style.strike
        for dot in dots { dot.selected = dot.color == style.color }
    }

    private func make() -> BarPanel {
        let views: [[NSView]] = [[smaller, bigger], [bold, italic, underline, strike], dots]
        let pad: CGFloat = 5, gap: CGFloat = 9, h: CGFloat = 34
        let width = pad * 2 + views.flatMap { $0 }.reduce(0) { $0 + $1.frame.width } + gap * CGFloat(views.count - 1)
        let panel = BarPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: h), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]

        let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: h))
        effect.material = .popover
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.maskImage = Self.roundedMask(radius: 9)
        var x = pad
        for (i, group) in views.enumerated() {
            if i > 0 {
                let line = NSBox(frame: NSRect(x: x + gap / 2 - 0.5, y: 8, width: 1, height: h - 16))
                line.boxType = .custom
                line.borderWidth = 0
                line.fillColor = NSColor.separatorColor
                effect.addSubview(line)
                x += gap
            }
            for view in group {
                view.frame.origin = NSPoint(x: x, y: (h - view.frame.height) / 2)
                effect.addSubview(view)
                x += view.frame.width
            }
        }
        panel.contentView = effect
        self.panel = panel
        return panel
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}
