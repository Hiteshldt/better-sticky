import AppKit

let headerHeight: CGFloat = 26

/// Frame maths for notes, kept free of windows so it can be tested.
enum DockGeometry {
    static let tabSize = NSSize(width: 20, height: 92)
    static let minNoteSize = NSSize(width: 170, height: 90)

    static func tabFrame(_ edge: DockEdge, centerY: CGFloat, in visible: NSRect) -> NSRect {
        let h = tabSize.height, w = tabSize.width
        let y = min(max(centerY - h / 2, visible.minY), visible.maxY - h)
        let x = edge == .left ? visible.minX : visible.maxX - w
        return NSRect(x: x, y: y, width: w, height: h)
    }

    /// The open note slides out from the edge with its top level with the tab's top.
    static func peekFrame(size: NSSize, _ edge: DockEdge, centerY: CGFloat, in visible: NSRect) -> NSRect {
        let w = min(size.width, visible.width), h = min(size.height, visible.height)
        let top = centerY + tabSize.height / 2
        let y = min(max(top - h, visible.minY), visible.maxY - h)
        let x = edge == .left ? visible.minX : visible.maxX - w
        return NSRect(x: x, y: y, width: w, height: h)
    }

    /// Fits `frame` inside `visible`, shrinking it if needed.
    static func fit(_ frame: NSRect, in visible: NSRect) -> NSRect {
        let w = min(frame.width, visible.width), h = min(frame.height, visible.height)
        let x = min(max(frame.minX, visible.minX), visible.maxX - w)
        let y = min(max(frame.minY, visible.minY), visible.maxY - h)
        return NSRect(x: x, y: y, width: w, height: h)
    }

    /// Leaves a note alone while its top bar can still be grabbed on some screen; otherwise moves it onto `fallback`.
    static func ensureReachable(_ frame: NSRect, screens: [NSRect], fallback: NSRect) -> NSRect {
        let bar = NSRect(x: frame.minX, y: frame.maxY - headerHeight, width: frame.width, height: headerHeight)
        let reachable = screens.contains { screen in
            let overlap = screen.intersection(bar)
            return !overlap.isNull && overlap.width >= 60 && overlap.height >= headerHeight - 1
        }
        return reachable ? frame : fit(frame, in: fallback)
    }

    /// An edge counts only when no other screen continues past it.
    static func isOuterEdge(_ edge: DockEdge, of screen: NSRect, among screens: [NSRect]) -> Bool {
        !screens.contains { other in
            guard other != screen, other.maxY > screen.minY, other.minY < screen.maxY else { return false }
            return edge == .left ? abs(other.maxX - screen.minX) < 2 : abs(other.minX - screen.maxX) < 2
        }
    }
}

final class HeaderButton: NSButton {
    init(symbol: String, tip: String, target: AnyObject, action: Selector) {
        super.init(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        setSymbol(symbol, tip: tip)
        isBordered = false
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        contentTintColor = .secondaryLabelColor
        setButtonType(.momentaryChange)
        self.target = target
        self.action = action
        alphaValue = 0
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func setSymbol(_ symbol: String, tip: String) {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        toolTip = tip
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The note's top bar: drag handle, double-click to fold, and the controls that appear on hover.
final class NoteHeaderView: NSView {
    weak var controller: NoteController?

    var color: NoteColor = .yellow {
        didSet { needsDisplay = true; colorButton.contentTintColor = color.swatch }
    }
    var collapsed = false {
        didSet {
            collapseButton.setSymbol(collapsed ? "chevron.down" : "chevron.up", tip: collapsed ? "Unfold" : "Fold")
            updateLabels()
        }
    }
    var pinned = true {
        didSet { pinButton.setSymbol(pinned ? "pin.fill" : "pin.slash", tip: pinned ? "Floating on top" : "Not floating on top") }
    }
    var docked = false { didSet { collapseButton.isHidden = docked } }

    private var titleText = ""
    private var progressText = ""
    private var hovering = false

    private let titleLabel = NSTextField(labelWithString: "")
    private let progressLabel = NSTextField(labelWithString: "")
    private lazy var colorButton = HeaderButton(symbol: "circle.fill", tip: "Colour", target: self, action: #selector(colorTapped(_:)))
    private lazy var pinButton = HeaderButton(symbol: "pin.fill", tip: "Floating on top", target: self, action: #selector(pinTapped))
    private lazy var collapseButton = HeaderButton(symbol: "chevron.up", tip: "Fold", target: self, action: #selector(collapseTapped))
    private lazy var menuButton = HeaderButton(symbol: "ellipsis", tip: "More", target: self, action: #selector(menuTapped(_:)))
    private lazy var closeButton = HeaderButton(symbol: "xmark", tip: "Close note (find it again in the menu bar)", target: self, action: #selector(closeTapped))
    private var controls: [HeaderButton] { [colorButton, pinButton, collapseButton, menuButton, closeButton] }

    override init(frame: NSRect) {
        super.init(frame: frame)
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isHidden = true
        progressLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        progressLabel.textColor = .secondaryLabelColor
        progressLabel.alignment = .right
        addSubview(titleLabel)
        addSubview(progressLabel)
        controls.forEach(addSubview)
        colorButton.contentTintColor = color.swatch
        colorButton.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: "Colour")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .regular))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func update(title: String, progress: String) {
        titleText = title
        progressText = progress
        updateLabels()
    }

    func setHover(_ on: Bool) {
        hovering = on
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            controls.forEach { $0.animator().alphaValue = on ? 1 : 0 }
        }
        updateLabels()
    }

    private func updateLabels() {
        titleLabel.stringValue = titleText
        titleLabel.isHidden = !collapsed
        progressLabel.stringValue = progressText
        progressLabel.isHidden = progressText.isEmpty || hovering
    }

    override func draw(_ dirtyRect: NSRect) {
        color.header.setFill()
        bounds.fill()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) { layoutControls() }

    func layoutControls() {
        let h = bounds.height, s: CGFloat = 20, y = (h - s) / 2
        colorButton.frame = NSRect(x: 5, y: y, width: s, height: s)
        var x = bounds.width - 5 - s
        for button in [closeButton, menuButton, collapseButton, pinButton] where !button.isHidden {
            button.frame = NSRect(x: x, y: y, width: s, height: s)
            x -= s
        }
        titleLabel.frame = NSRect(x: 28, y: (h - 16) / 2, width: max(0, x + s - 32), height: 16)
        progressLabel.frame = NSRect(x: bounds.width - 62, y: (h - 14) / 2, width: 54, height: 14)
    }

    // Anything that isn't a visible button drags the note.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        for button in controls where !button.isHidden && button.alphaValue > 0.05 && button.frame.contains(local) {
            return button
        }
        return self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            controller?.toggleCollapse()
            return
        }
        controller?.beginDrag()
    }

    override func mouseDragged(with event: NSEvent) { controller?.continueDrag() }
    override func mouseUp(with event: NSEvent) { controller?.endDrag() }

    @objc private func colorTapped(_ sender: NSButton) { controller?.showColorMenu(from: sender) }
    @objc private func pinTapped() { controller?.toggleFloating() }
    @objc private func collapseTapped() { controller?.toggleCollapse() }
    @objc private func menuTapped(_ sender: NSButton) { controller?.showMoreMenu(from: sender) }
    @objc private func closeTapped() { controller?.close() }
}

/// The slim tab a docked note shrinks to.
final class DockTabView: NSView {
    weak var controller: NoteController?
    var color: NoteColor = .yellow { didSet { needsDisplay = true } }
    var edge: DockEdge = .left { didSet { needsDisplay = true } }
    var title = "" { didSet { if oldValue != title { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        color.fill.setFill()
        bounds.fill()
        // A hairline on the open side so the tab reads against any wallpaper.
        NSColor.black.withAlphaComponent(0.08).setFill()
        let lineX = edge == .left ? bounds.maxX - 1 : bounds.minX
        NSRect(x: lineX, y: 0, width: 1, height: bounds.height).fill()

        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: bounds.midX, yBy: bounds.midY)
        transform.rotate(byDegrees: edge == .left ? 90 : -90)
        transform.concat()
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph
        ]
        let length = bounds.height - 14
        (title as NSString).draw(with: NSRect(x: -length / 2, y: -6, width: length, height: 13),
                                 options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { controller?.tabHovered(true) }
    override func mouseExited(with event: NSEvent) { controller?.tabHovered(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { controller?.beginDrag() }
    override func mouseDragged(with event: NSEvent) { controller?.continueDrag() }
    override func mouseUp(with event: NSEvent) { controller?.endDrag() }
}

final class ResizeGripView: NSView {
    weak var controller: NoteController?
    var mirrored = false { didSet { needsDisplay = true; window?.invalidateCursorRects(for: self) } }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.tertiaryLabelColor.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1.2
        path.lineCapStyle = .round
        let w = bounds.width
        for k: CGFloat in [5, 9] {
            if mirrored {
                path.move(to: NSPoint(x: 3, y: k))
                path.line(to: NSPoint(x: k, y: 3))
            } else {
                path.move(to: NSPoint(x: w - 3, y: k))
                path.line(to: NSPoint(x: w - k, y: 3))
            }
        }
        path.stroke()
    }

    override func resetCursorRects() {
        if #available(macOS 15.0, *) {
            addCursorRect(bounds, cursor: .frameResize(position: mirrored ? .bottomLeft : .bottomRight, directions: .all))
        } else {
            addCursorRect(bounds, cursor: .crosshair)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { controller?.beginResize() }
    override func mouseDragged(with event: NSEvent) { controller?.continueResize() }
    override func mouseUp(with event: NSEvent) { controller?.endResize() }
}

/// Holds the note (header, text, grip) and the docked tab, and swaps between them.
final class NoteRootView: NSView {
    enum Mode { case note, tab }

    weak var controller: NoteController? {
        didSet {
            header.controller = controller
            grip.controller = controller
            tab.controller = controller
        }
    }

    let header = NoteHeaderView(frame: NSRect(x: 0, y: 0, width: 260, height: headerHeight))
    let scroll: NSScrollView
    let textView: NoteTextView
    let grip = ResizeGripView(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
    let tab = DockTabView(frame: .zero)

    var mode: Mode = .note { didSet { if oldValue != mode { refresh() } } }
    /// Hides the contents (but keeps the coloured card) while the window animates between shapes.
    var contentHidden = false { didSet { if oldValue != contentHidden { refresh() } } }
    var collapsed = false { didSet { header.collapsed = collapsed; if oldValue != collapsed { refresh() } } }
    var dockEdge: DockEdge? {
        didSet {
            tab.edge = dockEdge ?? .left
            header.docked = dockEdge != nil
            grip.mirrored = dockEdge == .right
            refresh()
        }
    }
    var color: NoteColor = .yellow {
        didSet { header.color = color; tab.color = color; needsDisplay = true }
    }
    private var hovering = false

    override init(frame: NSRect) {
        (scroll, textView) = NoteTextView.makeScrollable()
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        addSubview(scroll)
        addSubview(header)
        addSubview(grip)
        addSubview(tab)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        guard mode == .note else { return }
        color.fill.setFill()
        bounds.fill()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) { layoutContent() }

    func layoutContent() {
        let b = bounds
        tab.frame = b
        // While the card is morphing (or is a tab) the contents keep their last layout.
        guard mode == .note, !contentHidden, b.width >= DockGeometry.minNoteSize.width - 1 else { return }
        header.frame = NSRect(x: 0, y: b.height - headerHeight, width: b.width, height: headerHeight)
        header.layoutControls()
        if !collapsed {
            scroll.frame = NSRect(x: 0, y: 0, width: b.width, height: max(0, b.height - headerHeight))
        }
        let g: CGFloat = 16
        grip.frame = dockEdge == .right ? NSRect(x: 0, y: 0, width: g, height: g) : NSRect(x: b.width - g, y: 0, width: g, height: g)
    }

    private func refresh() {
        let showNote = mode == .note && !contentHidden
        tab.isHidden = mode != .tab
        header.isHidden = !showNote
        scroll.isHidden = !showNote || collapsed
        grip.isHidden = !showNote || collapsed || !hovering
        if let layer {
            switch dockEdge {
            case .left?: layer.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            case .right?: layer.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
            case nil: layer.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            }
        }
        needsDisplay = true
        layoutContent()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        header.setHover(true)
        refresh()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        header.setHover(false)
        refresh()
    }
}
