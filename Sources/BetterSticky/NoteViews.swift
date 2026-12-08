import AppKit

let headerHeight: CGFloat = 26
let pageBarHeight: CGFloat = 26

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

/// A view painted through its layer, so resizing never redraws it.
class FilledView: NSView {
    var fill: NSColor = .clear { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance { self.layer?.backgroundColor = self.fill.cgColor }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

class HeaderButton: NSButton {
    private var hovering = false { didSet { updateHighlight() } }

    init(symbol: String, tip: String, target: AnyObject, action: Selector, pointSize: CGFloat = 11) {
        super.init(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        setSymbol(symbol, tip: tip, pointSize: pointSize)
        isBordered = false
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        contentTintColor = .secondaryLabelColor
        setButtonType(.momentaryChange)
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.cornerCurve = .continuous
        self.target = target
        self.action = action
        alphaValue = 0
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func setSymbol(_ symbol: String, tip: String, pointSize: CGFloat = 11) {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold))
        toolTip = tip
    }

    private func updateHighlight() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.layer?.backgroundColor = self.hovering ? NSColor.labelColor.withAlphaComponent(0.09).cgColor : nil
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The colour dot: click for colours, or grab it and the note shrinks to its tab, ready to drop on a screen edge.
final class ColorDotButton: HeaderButton {
    weak var controller: NoteController?

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let start = NSEvent.mouseLocation
        var grabbed = false
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let p = NSEvent.mouseLocation
            if next.type == .leftMouseUp {
                if grabbed { controller?.endDrag(at: p) } else { sendAction(action, to: target) }
                return
            }
            if grabbed {
                controller?.continueDrag(at: p)
            } else if hypot(p.x - start.x, p.y - start.y) >= 4 {
                grabbed = true
                controller?.beginChipDrag(at: p)
            }
        }
    }
}

/// The note's top bar: drag handle, double-click to fold, and the controls that appear on hover.
final class NoteHeaderView: FilledView {
    weak var controller: NoteController? { didSet { colorButton.controller = controller } }

    var color: NoteColor = .yellow {
        didSet { fill = color.header; colorButton.contentTintColor = color.swatch }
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
    var docked = false { didSet { collapseButton.isHidden = docked; layoutControls() } }

    private var titleText = ""
    private var progressText = ""
    private var hovering = false

    private let titleLabel = NSTextField(labelWithString: "")
    private let progressLabel = NSTextField(labelWithString: "")
    private lazy var colorButton = ColorDotButton(symbol: "circle.fill", tip: "Click for colours. Drag to tuck the note into a screen edge.", target: self, action: #selector(colorTapped(_:)), pointSize: 10)
    private lazy var addButton = HeaderButton(symbol: "plus", tip: "New tab or note, or open another note", target: self, action: #selector(addTapped(_:)))
    private lazy var pinButton = HeaderButton(symbol: "pin.fill", tip: "Floating on top", target: self, action: #selector(pinTapped))
    private lazy var collapseButton = HeaderButton(symbol: "chevron.up", tip: "Fold", target: self, action: #selector(collapseTapped))
    private lazy var menuButton = HeaderButton(symbol: "ellipsis", tip: "More", target: self, action: #selector(menuTapped(_:)))
    private lazy var closeButton = HeaderButton(symbol: "xmark", tip: "Close note (find it again in the menu bar)", target: self, action: #selector(closeTapped))
    private var controls: [HeaderButton] { [colorButton, addButton, pinButton, collapseButton, menuButton, closeButton] }

    override init(frame: NSRect) {
        super.init(frame: frame)
        fill = color.header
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
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func update(title: String, progress: String) {
        guard title != titleText || progress != progressText else { return }
        titleText = title
        progressText = progress
        updateLabels()
    }

    func setHover(_ on: Bool) {
        hovering = on
        Motion.fade(controls, to: on ? 1 : 0, duration: on ? 0.12 : 0.18)
        Motion.fade([progressLabel], to: on ? 0 : 1, duration: 0.12)
    }

    private func updateLabels() {
        titleLabel.stringValue = titleText
        titleLabel.isHidden = !collapsed
        progressLabel.stringValue = progressText
        progressLabel.isHidden = progressText.isEmpty
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) { layoutControls() }

    func layoutControls() {
        let h = bounds.height, s: CGFloat = 20, y = (h - s) / 2
        colorButton.frame = NSRect(x: 5, y: y, width: s, height: s)
        var x = bounds.width - 5 - s
        for button in [closeButton, menuButton, collapseButton, pinButton, addButton] where !button.isHidden {
            button.frame = NSRect(x: x, y: y, width: s, height: s)
            x -= s + 1
        }
        titleLabel.frame = NSRect(x: 29, y: (h - 16) / 2, width: max(0, x + s - 32), height: 16)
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
    @objc private func addTapped(_ sender: NSButton) { controller?.showAddMenu(from: sender) }
    @objc private func pinTapped() { controller?.toggleFloating() }
    @objc private func collapseTapped() { controller?.toggleCollapse() }
    @objc private func menuTapped(_ sender: NSButton) { controller?.showMoreMenu(from: sender) }
    @objc private func closeTapped() { controller?.close() }
}

/// The row of tabs under the top bar, shown once a note has two or more.
/// Click to switch, drag to reorder, × to close, right-click for more, double-click the empty space for a new tab.
final class PageBarView: NSView {
    weak var controller: NoteController?
    var titles: [String] = [] { didSet { if oldValue != titles { needsDisplay = true } } }
    var selected = 0 { didSet { if oldValue != selected { needsDisplay = true } } }

    private enum Spot: Equatable { case page(Int), close(Int), plus }
    private var hover: Spot?
    private var dragging: Int?

    private let inset: CGFloat = 6
    private let gap: CGFloat = 3
    private let plusWidth: CGFloat = 22

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize.width != frame.width
        super.setFrameSize(newSize)
        if changed { needsDisplay = true }
    }

    // MARK: Geometry

    private var pageWidth: CGFloat {
        let n = CGFloat(max(1, titles.count))
        let room = bounds.width - inset * 2 - plusWidth - gap * n
        return max(34, min(150, room / n))
    }

    private func pageRect(_ i: Int) -> NSRect {
        NSRect(x: inset + CGFloat(i) * (pageWidth + gap), y: 4, width: pageWidth, height: bounds.height - 8)
    }

    private func closeRect(_ i: Int) -> NSRect {
        let r = pageRect(i)
        return NSRect(x: r.maxX - 18, y: r.midY - 7, width: 14, height: 14)
    }

    private var plusRect: NSRect {
        let x = titles.isEmpty ? inset : pageRect(titles.count - 1).maxX + gap
        return NSRect(x: min(x, bounds.width - plusWidth - 2), y: 4, width: plusWidth, height: bounds.height - 8)
    }

    private func spot(at p: NSPoint) -> Spot? {
        if plusRect.contains(p) { return .plus }
        for i in titles.indices where pageRect(i).contains(p) {
            return showsClose(i) && closeRect(i).insetBy(dx: -2, dy: -2).contains(p) ? .close(i) : .page(i)
        }
        return nil
    }

    private func showsClose(_ i: Int) -> Bool {
        guard titles.count > 1, pageWidth >= 60 else { return false }
        if case .page(let h) = hover, h == i { return true }
        if case .close(let h) = hover, h == i { return true }
        return false
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.07).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        for (i, title) in titles.enumerated() {
            let r = pageRect(i)
            let isSelected = i == selected
            let hovered = hover == .page(i) || hover == .close(i)
            if isSelected || hovered {
                NSColor.labelColor.withAlphaComponent(isSelected ? 0.11 : 0.05).setFill()
                NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
            }
            let close = showsClose(i)
            var textRect = r.insetBy(dx: 8, dy: 0)
            if close { textRect.size.width -= 12 }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: isSelected ? .semibold : .regular),
                .foregroundColor: isSelected ? NSColor.labelColor : NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph
            ]
            (title as NSString).draw(with: NSRect(x: textRect.minX, y: r.midY - 7, width: max(0, textRect.width), height: 15),
                                     options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)
            if close {
                let c = closeRect(i)
                if hover == .close(i) {
                    NSColor.labelColor.withAlphaComponent(0.12).setFill()
                    NSBezierPath(ovalIn: c).fill()
                }
                drawCross(in: c.insetBy(dx: 4, dy: 4), diagonal: true)
            }
        }
        let p = plusRect
        if hover == .plus {
            NSColor.labelColor.withAlphaComponent(0.07).setFill()
            NSBezierPath(roundedRect: p, xRadius: 6, yRadius: 6).fill()
        }
        drawCross(in: NSRect(x: p.midX - 4.5, y: p.midY - 4.5, width: 9, height: 9), diagonal: false)
    }

    private func drawCross(in r: NSRect, diagonal: Bool) {
        let path = NSBezierPath()
        path.lineWidth = 1.4
        path.lineCapStyle = .round
        if diagonal {
            path.move(to: NSPoint(x: r.minX, y: r.minY)); path.line(to: NSPoint(x: r.maxX, y: r.maxY))
            path.move(to: NSPoint(x: r.minX, y: r.maxY)); path.line(to: NSPoint(x: r.maxX, y: r.minY))
        } else {
            path.move(to: NSPoint(x: r.midX, y: r.minY)); path.line(to: NSPoint(x: r.midX, y: r.maxY))
            path.move(to: NSPoint(x: r.minX, y: r.midY)); path.line(to: NSPoint(x: r.maxX, y: r.midY))
        }
        NSColor.secondaryLabelColor.setStroke()
        path.stroke()
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    private func setHover(_ spot: Spot?) {
        guard spot != hover else { return }
        hover = spot
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) { setHover(spot(at: convert(event.locationInWindow, from: nil))) }
    override func mouseEntered(with event: NSEvent) { setHover(spot(at: convert(event.locationInWindow, from: nil))) }
    override func mouseExited(with event: NSEvent) { setHover(nil) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        switch spot(at: p) {
        case .plus?: controller?.newPage()
        case .close(let i)?: controller?.closePage(i)
        case .page(let i)?:
            controller?.selectPage(i)
            dragging = i
        case nil:
            if event.clickCount == 2 { controller?.newPage() }
        }
    }

    // Middle-click closes a tab, as in a browser.
    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2 else { return super.otherMouseUp(with: event) }
        switch spot(at: convert(event.locationInWindow, from: nil)) {
        case .page(let i)?, .close(let i)?: controller?.closePage(i)
        default: break
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let from = dragging, titles.count > 1 else { return }
        let x = convert(event.locationInWindow, from: nil).x
        let to = min(max(Int((x - inset) / (pageWidth + gap)), 0), titles.count - 1)
        guard to != from else { return }
        controller?.movePage(from: from, to: to)
        dragging = to
        hover = .page(to)
    }

    override func mouseUp(with event: NSEvent) { dragging = nil }

    override func menu(for event: NSEvent) -> NSMenu? {
        let p = convert(event.locationInWindow, from: nil)
        switch spot(at: p) {
        case .page(let i)?, .close(let i)?: return controller?.pageMenu(for: i)
        default: return nil
        }
    }
}

/// The slim tab a docked note shrinks to.
final class DockTabView: NSView {
    weak var controller: NoteController?
    var color: NoteColor = .yellow { didSet { needsDisplay = true } }
    var edge: DockEdge = .left { didSet { needsDisplay = true } }
    var title = "" { didSet { if oldValue != title { needsDisplay = true } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("not used") }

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

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("not used") }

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

/// Everything inside an open note: top bar, tabs, text and the resize grip.
final class NoteCardView: NSView {
    let header = NoteHeaderView(frame: NSRect(x: 0, y: 0, width: 260, height: headerHeight))
    let pageBar = PageBarView(frame: NSRect(x: 0, y: 0, width: 260, height: pageBarHeight))
    let scroll: NSScrollView
    let textView: NoteTextView
    let grip = ResizeGripView(frame: NSRect(x: 0, y: 0, width: 16, height: 16))

    var showsPages = false {
        didSet {
            guard oldValue != showsPages else { return }
            pageBar.isHidden = !showsPages || collapsed
            pageBar.alphaValue = 1
            layoutParts()
        }
    }
    private(set) var collapsed = false
    var gripOnLeft = false { didSet { grip.mirrored = gripOnLeft; layoutParts() } }

    override init(frame: NSRect) {
        (scroll, textView) = NoteTextView.makeScrollable()
        super.init(frame: frame)
        wantsLayer = true
        pageBar.isHidden = true
        grip.alphaValue = 0
        addSubview(scroll)
        addSubview(pageBar)
        addSubview(header)
        addSubview(grip)
        layoutParts()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func resizeSubviews(withOldSize oldSize: NSSize) { layoutParts() }

    func layoutParts() {
        let b = bounds
        header.frame = NSRect(x: 0, y: b.height - headerHeight, width: b.width, height: headerHeight)
        header.layoutControls()
        // Folded down to the top bar: the body keeps its last layout, ready for unfolding.
        guard b.height > headerHeight + 8 else { return }
        var top = b.height - headerHeight
        if showsPages {
            pageBar.frame = NSRect(x: 0, y: top - pageBarHeight, width: b.width, height: pageBarHeight)
            top -= pageBarHeight
        }
        scroll.frame = NSRect(x: 0, y: 0, width: b.width, height: max(0, top))
        let g: CGFloat = 16
        grip.frame = gripOnLeft ? NSRect(x: 0, y: 0, width: g, height: g) : NSRect(x: b.width - g, y: 0, width: g, height: g)
    }

    private var body: [NSView] { showsPages ? [scroll, pageBar] : [scroll] }

    func setCollapsed(_ on: Bool, animated: Bool) {
        collapsed = on
        header.collapsed = on
        grip.isHidden = on
        let views = body
        if on {
            Motion.fade(views, to: 0, duration: animated ? 0.14 : 0) { [weak self] in
                guard let self, self.collapsed else { return }
                views.forEach { $0.isHidden = true }
            }
        } else {
            views.forEach { view in
                if view.isHidden || !animated { view.alphaValue = animated ? 0 : 1 }
                view.isHidden = false
            }
            Motion.fade(views, to: 1, duration: animated ? 0.26 : 0)
        }
    }
}

/// The note's window content: the coloured card, and the docked tab. Swaps between them with a crossfade.
final class NoteRootView: FilledView {
    enum Mode { case note, tab }

    /// While the window animates, the card keeps this size and rides along the inner side,
    /// so the note slides like a drawer instead of squashing its text.
    struct Pin {
        var size: NSSize
        var anchorRight: Bool
    }

    weak var controller: NoteController? {
        didSet {
            card.header.controller = controller
            card.pageBar.controller = controller
            card.grip.controller = controller
            tab.controller = controller
        }
    }

    let card = NoteCardView(frame: NSRect(x: 0, y: 0, width: 260, height: 230))
    let tab = DockTabView(frame: NSRect(origin: .zero, size: DockGeometry.tabSize))
    private(set) var mode: Mode = .note
    var pin: Pin? { didSet { layoutChildren() } }

    var dockEdge: DockEdge? {
        didSet {
            tab.edge = dockEdge ?? .left
            card.header.docked = dockEdge != nil
            card.gripOnLeft = dockEdge == .right
            updateCorners()
            layoutChildren()
        }
    }
    var color: NoteColor = .yellow {
        didSet { fill = color.fill; card.header.color = color; tab.color = color }
    }
    private var hovering = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        fill = color.fill
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        addSubview(card)
        addSubview(tab)
        setMode(.note, animated: false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func resizeSubviews(withOldSize oldSize: NSSize) { layoutChildren() }

    func layoutChildren() {
        let b = bounds
        if let pin {
            card.frame = NSRect(x: pin.anchorRight ? b.width - pin.size.width : 0, y: b.height - pin.size.height,
                                width: pin.size.width, height: pin.size.height)
        } else if mode == .note {
            card.frame = b
        }
        // The tab stays on the screen edge, at the top.
        let t = DockGeometry.tabSize
        tab.frame = NSRect(x: dockEdge == .right ? b.width - t.width : 0, y: b.height - t.height, width: t.width, height: t.height)
    }

    func setMode(_ new: Mode, animated: Bool, duration: Double = 0.2) {
        mode = new
        let show: NSView = new == .note ? card : tab
        let hide: NSView = new == .note ? tab : card
        layoutChildren()
        show.isHidden = false
        guard animated, !Motion.reduced else {
            show.alphaValue = 1
            hide.alphaValue = 0
            hide.isHidden = true
            return
        }
        hide.isHidden = false
        Motion.fade([show], to: 1, duration: duration)
        Motion.fade([hide], to: 0, duration: duration * 0.7) { [weak self] in
            if self?.mode == new { hide.isHidden = true }
        }
    }

    private func updateCorners() {
        switch dockEdge {
        case .left?: layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        case .right?: layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        case nil: layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }

    private func setHover(_ on: Bool) {
        guard on != hovering else { return }
        hovering = on
        card.header.setHover(on)
        Motion.fade([card.grip], to: on ? 1 : 0, duration: 0.15)
    }
}

/// Shows where a dragged note will dock if it's let go now: a ghost of its tab on the screen edge.
final class DockPreview {
    private var panel: NSPanel?
    private(set) var frame: NSRect?

    func show(_ frame: NSRect, edge: DockEdge, color: NoteColor, level: NSWindow.Level) {
        let panel = self.panel ?? make()
        let view = panel.contentView as! FilledView
        view.fill = color.swatch.withAlphaComponent(0.55)
        view.layer?.maskedCorners = edge == .left ? [.layerMaxXMinYCorner, .layerMaxXMaxYCorner] : [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        panel.level = level
        if self.frame == nil {
            panel.setFrame(frame, display: true)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            Motion.fade(panel, to: 1, duration: 0.12)
        } else if self.frame != frame {
            panel.setFrame(frame, display: true)
        }
        self.frame = frame
    }

    func hide() {
        guard frame != nil, let panel else { return }
        frame = nil
        Motion.fade(panel, to: 0, duration: 0.12) { [weak self] in
            if self?.frame == nil { panel.orderOut(nil) }
        }
    }

    func close() {
        frame = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }

    private func make() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: DockGeometry.tabSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        let view = FilledView(frame: panel.contentLayoutRect)
        view.layer?.cornerRadius = 8
        view.layer?.cornerCurve = .continuous
        view.autoresizingMask = [.width, .height]
        panel.contentView = view
        self.panel = panel
        return panel
    }
}
