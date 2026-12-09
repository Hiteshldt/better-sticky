import AppKit

/// A borderless panel that floats over other apps (full-screen ones included) without activating Better Sticky.
final class NotePanel: NSPanel {
    weak var controller: NoteController?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            orderFrontRegardless()
            controller?.noteClicked()
        }
        // ⌃Tab and ⌃⇧Tab switch tabs (the text view would otherwise take them).
        if event.type == .keyDown, event.keyCode == 48, event.modifierFlags.contains(.control), let controller {
            controller.cyclePage(event.modifierFlags.contains(.shift) ? -1 : 1)
            return
        }
        // Esc tucks a note that slid out of the screen edge back in.
        if event.type == .keyDown, event.keyCode == 53, event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty,
           let controller, controller.peeking, (firstResponder as? NSTextView)?.hasMarkedText() != true {
            controller.retract(force: true)
            return
        }
        super.sendEvent(event)
    }

    // The app is never active, so the usual Edit menu shortcuts are handled here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command {
            switch key {
            case "x": return perform(#selector(NSText.cut(_:)))
            case "c": return perform(#selector(NSText.copy(_:)))
            case "v": return perform(#selector(NSText.paste(_:)))
            case "a": return perform(#selector(NSText.selectAll(_:)))
            case "z":
                if let undo = firstResponder?.undoManager, undo.canUndo { undo.undo() }
                return true
            case "w":
                // ⌘W closes the tab, as in a browser; the last tab closes the note.
                if let controller, controller.note.pages.count > 1 {
                    controller.closePage(controller.note.current)
                } else {
                    controller?.close()
                }
                return true
            case "n":
                AppController.shared?.newNote()
                return true
            case "o":
                AppController.shared?.showNotesManager()
                return true
            case "t":
                controller?.newPage()
                return true
            case "l":
                controller?.textView.toggleChecklist()
                return true
            case "b":
                return format { $0.toggle(.bold) }
            case "i":
                return format { $0.toggle(.italic) }
            case "u":
                return format { $0.toggle(.underline) }
            case "=", "+":
                return format { $0.stepSize(1) }
            case "-":
                return format { $0.stepSize(-1) }
            default:
                // ⌘1 … ⌘8 pick a tab, ⌘9 the last one, as in a browser.
                if let n = Int(key), (1...9).contains(n), let controller {
                    controller.selectPage(n == 9 ? controller.note.pages.count - 1 : n - 1)
                    return true
                }
            }
        } else if flags == [.command, .shift] {
            switch key {
            case "z":
                if let undo = firstResponder?.undoManager, undo.canRedo { undo.redo() }
                return true
            case "]", "}":
                controller?.cyclePage(1)
                return true
            case "[", "{":
                controller?.cyclePage(-1)
                return true
            case "t":
                controller?.reopenClosedPage()
                return true
            case "x":
                return format { $0.toggle(.strike) }
            case "=", "+":
                return format { $0.stepSize(1) }
            case "w":
                controller?.close()
                return true
            default: break
            }
        } else if flags == [.command, .option], event.keyCode == 123 || event.keyCode == 124 {
            // ⌥⌘← and ⌥⌘→, as in Chrome.
            controller?.cyclePage(event.keyCode == 124 ? 1 : -1)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Formatting shortcuts work while typing in the note.
    private func format(_ change: (NoteTextView) -> Void) -> Bool {
        guard let controller, firstResponder === controller.textView else { return false }
        change(controller.textView)
        controller.formatBar.update()
        return true
    }

    private func perform(_ action: Selector) -> Bool {
        firstResponder?.tryToPerform(action, with: nil) ?? false
    }
}

/// One sticky note on screen: its window, tabs, dragging, folding, docking to a screen edge, and saving.
final class NoteController: NSObject, NSWindowDelegate, NSTextViewDelegate {
    private(set) var note: Note
    let panel: NotePanel
    let root: NoteRootView
    weak var app: AppController?

    private(set) var peeking = false
    /// True once a note that slid out of the edge was clicked or opened to type in. Until then it slides back
    /// as soon as the pointer leaves, so a hover that was only a look closes straight away.
    private var peekEngaged = false
    private let mover = FrameAnimator()
    /// False while fading out, so a fade that finishes late doesn't hide a note that was shown again.
    private var wantsVisible = false

    private enum DragMode { case none, free, tab, chip }
    private var dragMode: DragMode = .none
    private var dragStartMouse = NSPoint.zero
    private var dragStartFrame = NSRect.zero
    private var dragMoved = false
    private var dragDimmed = false
    private var resizeStartMouse = NSPoint.zero
    private var resizeStartFrame = NSRect.zero
    private let preview = DockPreview()
    private(set) lazy var formatBar = FormatBar(textView: textView)
    /// Tabs closed with writing in them, newest last, for ⇧⌘T. `trashID` is the copy kept in Recently Deleted.
    private var closedPages: [(page: NotePage, index: Int, trashID: UUID?)] = []
    private var hoverWork: DispatchWorkItem?
    private var peekTimer: Timer?
    private var outsideSince: Date?
    /// Where the cursor was in each tab, so switching back lands in the same place.
    private var selections: [UUID: NSRange] = [:]

    var id: UUID { note.id }
    var textView: NoteTextView { root.card.textView }
    var title: String { note.title }
    private var opacity: CGFloat { CGFloat(Prefs.shared.opacity) }
    /// Never smaller than a usable note, so a bad size on disk repairs itself.
    private var fullSize: NSSize {
        NSSize(width: max(note.frame.cg.width, DockGeometry.minNoteSize.width),
               height: max(note.frame.cg.height, DockGeometry.minNoteSize.height))
    }

    init(note: Note, app: AppController?) {
        self.note = note
        self.app = app
        let frame = note.frame.cg
        panel = NotePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        root = NoteRootView(frame: NSRect(origin: .zero, size: frame.size))
        super.init()

        panel.controller = self
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.worksWhenModal = true
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.minSize = NSSize(width: DockGeometry.tabSize.width, height: headerHeight)
        panel.contentView = root
        panel.delegate = self

        root.controller = self
        textView.delegate = self
        textView.onMouseUp = { [weak self] in self?.formatBar.update() }
        applyAppearance()
        root.dockEdge = note.dock
        loadPage()
        refreshPages()
        root.card.frame = NSRect(origin: .zero, size: fullSize)
        root.card.setCollapsed(note.collapsed && note.dock == nil, animated: false)
        root.setMode(note.dock == nil ? .note : .tab, animated: false)
        panel.setFrame(targetFrame(), display: false)
    }

    // MARK: Showing

    func show(focus: Bool) {
        wantsVisible = true
        if !panel.isVisible {
            mover.stop()
            panel.setFrame(targetFrame(), display: true)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            Motion.fade(panel, to: opacity, duration: 0.18)
            DispatchQueue.main.async { self.panel.invalidateShadow() }
        } else {
            if panel.alphaValue < opacity { Motion.fade(panel, to: opacity, duration: 0.12) }
            panel.orderFrontRegardless()
        }
        guard focus else { return }
        reveal()
    }

    /// Makes the note readable and puts the cursor in it: opens a docked note, unfolds a folded one.
    private func reveal() {
        if note.dock != nil {
            peek(focus: true)
        } else {
            if note.collapsed { toggleCollapse() }
            focusText()
        }
    }

    func focusText() {
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(textView)
    }

    func hideWindow() {
        wantsVisible = false
        formatBar.hide()
        stopPeekWatch()
        hoverWork?.cancel()
        if peeking {
            // Hidden while open from the edge: come back as a tab.
            peeking = false
            mover.stop()
            root.pin = nil
            root.setMode(.tab, animated: false)
            panel.orderOut(nil)
            return
        }
        Motion.fade(panel, to: 0, duration: 0.14) { [weak self] in
            guard let self, !self.wantsVisible else { return }
            self.mover.stop()
            self.panel.orderOut(nil)
        }
    }

    func teardown(animated: Bool = false) {
        wantsVisible = false
        mover.stop()
        preview.close()
        formatBar.close()
        stopPeekWatch()
        hoverWork?.cancel()
        textView.delegate = nil
        panel.delegate = nil
        panel.controller = nil
        root.controller = nil
        let panel = self.panel
        let finish = { panel.orderOut(nil); panel.close() }
        if animated, panel.isVisible {
            Motion.fade(panel, to: 0, duration: 0.14, completion: finish)
        } else {
            finish()
        }
    }

    func applyAppearance() {
        root.color = note.color
        root.card.header.pinned = note.floating
        panel.level = note.floating ? .floating : .normal
        panel.sharingType = note.hiddenFromCapture ? .none : .readOnly
        if wantsVisible { panel.alphaValue = opacity }
        textView.fontSize = CGFloat(Prefs.shared.fontSize)
    }

    private func refreshLabels() {
        root.card.header.update(title: note.title, progress: NoteText.progress(note.text))
        root.tab.title = note.title
        root.card.pageBar.titles = note.pages.map(\.title)
    }

    private func save() {
        note.updated = Date()
        app?.store.upsert(note)
    }

    /// Replaces the note's stored frame (Arrange › Stack / Tile).
    func setFrame(_ frame: NSRect, animated: Bool) {
        guard note.dock == nil else { return }
        note.frame = Rect(frame)
        save()
        move(to: targetFrame(), duration: animated ? 0.45 : 0)
    }

    // MARK: Frames

    private func dockScreen() -> NSScreen {
        NSScreen.screens.first { $0.displayID == note.dockScreen }
            ?? NSScreen.screens.first { $0.frame.contains(NSPoint(x: $0.frame.midX, y: note.dockY)) }
            ?? NSScreen.main ?? NSScreen.screens[0]
    }

    func targetFrame() -> NSRect {
        if let edge = note.dock {
            let visible = dockScreen().visibleFrame
            return peeking
                ? DockGeometry.peekFrame(size: fullSize, edge, centerY: note.dockY, in: visible)
                : DockGeometry.tabFrame(edge, centerY: note.dockY, in: visible)
        }
        let f = NSRect(origin: note.frame.cg.origin, size: fullSize)
        return note.collapsed ? NSRect(x: f.minX, y: f.maxY - headerHeight, width: f.width, height: headerHeight) : f
    }

    /// Springs the window to `frame`. A duration of 0 (or Reduce Motion) jumps there.
    private func move(to frame: NSRect, duration: Double = 0.42, completion: (() -> Void)? = nil) {
        guard duration > 0, panel.isVisible, !Motion.reduced else {
            mover.stop()
            panel.setFrame(frame, display: true)
            settle()
            completion?()
            return
        }
        mover.move(panel, to: frame, duration: duration) { [weak self] in
            self?.settle()
            completion?()
        }
    }

    private func settle() {
        root.layoutChildren()
        panel.invalidateShadow()
    }

    /// Called when screens are added, removed or rearranged.
    func screensChanged() {
        if note.dock == nil {
            let fallback = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
            let fixed = DockGeometry.ensureReachable(note.frame.cg, screens: NSScreen.screens.map(\.visibleFrame), fallback: fallback)
            if fixed != note.frame.cg { note.frame = Rect(fixed); save() }
        }
        mover.stop()
        root.pin = nil
        panel.setFrame(targetFrame(), display: true)
        settle()
    }

    // MARK: Folding

    func toggleCollapse() {
        guard note.dock == nil else { return }
        formatBar.hide()
        note.collapsed.toggle()
        save()
        if note.collapsed, panel.firstResponder === textView { panel.makeFirstResponder(nil) }
        root.pin = .init(size: fullSize, anchorRight: false)
        root.card.setCollapsed(note.collapsed, animated: true)
        move(to: targetFrame(), duration: 0.38) { [weak self] in self?.root.pin = nil }
    }

    // MARK: Docking

    func dock(_ edge: DockEdge, screen: NSScreen, centerY: CGFloat) {
        note.dock = edge
        note.dockScreen = screen.displayID
        note.dockY = Double(centerY)
        note.collapsed = false
        peeking = false
        stopPeekWatch()
        panel.makeFirstResponder(nil)
        root.pin = .init(size: panel.frame.size, anchorRight: edge == .left)
        root.dockEdge = edge
        root.setMode(.tab, animated: true, duration: 0.18)
        save()
        move(to: targetFrame()) { [weak self] in
            guard let self, self.note.dock != nil, !self.peeking else { return }
            self.root.pin = nil
            self.root.card.setCollapsed(false, animated: false)
        }
    }

    func undock(to frame: NSRect, animated: Bool) {
        let edge = note.dock
        let fromTab = root.mode == .tab
        note.dock = nil
        note.dockScreen = nil
        note.collapsed = false
        note.frame = Rect(NSRect(origin: frame.origin, size: fullSize))
        peeking = false
        stopPeekWatch()
        root.card.setCollapsed(false, animated: false)
        if animated, fromTab, let edge {
            root.pin = .init(size: fullSize, anchorRight: edge == .left)
        }
        root.dockEdge = nil
        root.setMode(.note, animated: animated && fromTab)
        save()
        move(to: targetFrame(), duration: animated ? 0.42 : 0) { [weak self] in self?.root.pin = nil }
    }

    func dockFromMenu(_ edge: DockEdge) {
        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens[0]
        dock(edge, screen: screen, centerY: panel.frame.maxY - DockGeometry.tabSize.height / 2)
    }

    func undockFromMenu() {
        guard let edge = note.dock else { return }
        let visible = dockScreen().visibleFrame
        var f = DockGeometry.peekFrame(size: fullSize, edge, centerY: note.dockY, in: visible)
        f.origin.x += edge == .left ? 24 : -24
        undock(to: f, animated: true)
    }

    func peek(focus: Bool) {
        guard let edge = note.dock else { return }
        hoverWork?.cancel()
        if peeking {
            if focus { peekEngaged = true; focusText() }
            return
        }
        peeking = true
        peekEngaged = focus
        root.pin = .init(size: fullSize, anchorRight: edge == .left)
        root.setMode(.note, animated: true, duration: 0.22)
        panel.orderFrontRegardless()
        // Take the keyboard straight away, so typing during the slide isn't lost.
        if focus { focusText() }
        move(to: targetFrame()) { [weak self] in
            guard let self, self.peeking else { return }
            self.root.pin = nil
        }
        startPeekWatch()
    }

    /// A click inside an open docked note keeps it open while you work in it.
    func noteClicked() {
        if peeking { peekEngaged = true }
    }

    func retract(force: Bool = false, fast: Bool = false) {
        guard let edge = note.dock, peeking, dragMode == .none else { return }
        if force, panel.firstResponder === textView { panel.makeFirstResponder(nil) }
        formatBar.hide()
        peeking = false
        peekEngaged = false
        stopPeekWatch()
        root.pin = .init(size: panel.frame.size, anchorRight: edge == .left)
        root.setMode(.tab, animated: true, duration: fast ? 0.12 : 0.16)
        move(to: targetFrame(), duration: fast ? 0.26 : 0.36) { [weak self] in
            guard let self, self.note.dock != nil, !self.peeking else { return }
            self.root.pin = nil
        }
    }

    func tabHovered(_ inside: Bool) {
        hoverWork?.cancel()
        guard inside, Prefs.shared.revealOnHover, dragMode == .none, note.dock != nil, !peeking else { return }
        let work = DispatchWorkItem { [weak self] in self?.peek(focus: false) }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    /// While a docked note is open, it slides back once the pointer has left it and you aren't typing in it.
    private func startPeekWatch() {
        stopPeekWatch()
        outsideSince = nil
        peekTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.checkPeek() }
        }
    }

    private func stopPeekWatch() {
        peekTimer?.invalidate()
        peekTimer = nil
        outsideSince = nil
    }

    private func checkPeek() {
        guard peeking else { stopPeekWatch(); return }
        let inside = panel.frame.insetBy(dx: -6, dy: -6).contains(NSEvent.mouseLocation)
        if inside || (peekEngaged && panel.isKeyWindow) || dragMode != .none || NSEvent.pressedMouseButtons != 0 {
            outsideSince = nil
            return
        }
        if let since = outsideSince {
            if Date().timeIntervalSince(since) > (peekEngaged ? 0.45 : 0.08) { retract(fast: !peekEngaged) }
        } else {
            outsideSince = Date()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        formatBar.hide()
        if peeking { outsideSince = nil }
    }

    /// Which edge a drag would dock to if dropped now: the pointer at the edge, or the note pushed a little past it.
    /// The tab-sized chip (grabbed by its colour dot) docks from further away.
    private func dockCandidate(_ mouse: NSPoint) -> (DockEdge, NSScreen)? {
        guard let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(mouse) }) else { return nil }
        let frames = NSScreen.screens.map(\.frame)
        let f = panel.frame
        let visible = screen.visibleFrame
        let chip = dragMode == .chip
        let reach: CGFloat = chip ? 90 : 16
        let push: CGFloat = 12
        if DockGeometry.isOuterEdge(.left, of: screen.frame, among: frames),
           mouse.x <= screen.frame.minX + reach || (!chip && f.minX <= visible.minX - push) || (note.dock == .left && f.minX <= visible.minX + 24) {
            return (.left, screen)
        }
        if DockGeometry.isOuterEdge(.right, of: screen.frame, among: frames),
           mouse.x >= screen.frame.maxX - reach || (!chip && f.maxX >= visible.maxX + push) || (note.dock == .right && f.maxX >= visible.maxX - 24) {
            return (.right, screen)
        }
        return nil
    }

    /// Where the tab's middle goes if the note docks now.
    private func dockCenterY(_ mouse: NSPoint) -> CGFloat {
        dragMode == .chip ? panel.frame.midY : min(mouse.y, panel.frame.maxY - DockGeometry.tabSize.height / 2)
    }

    /// Fades the note a little and shows a ghost of its tab where it would dock.
    private func updateDockHint(_ mouse: NSPoint) {
        let candidate = dockCandidate(mouse)
        let dim = candidate != nil && dragMode == .free
        if dim != dragDimmed {
            dragDimmed = dim
            Motion.fade(panel, to: dim ? min(opacity, 0.55) : opacity, duration: 0.12)
        }
        if let (edge, screen) = candidate, !(peeking && note.dock == edge && note.dockScreen == screen.displayID) {
            preview.show(DockGeometry.tabFrame(edge, centerY: dockCenterY(mouse), in: screen.visibleFrame),
                         edge: edge, color: note.color, level: panel.level)
        } else {
            preview.hide()
        }
    }

    // MARK: Dragging

    func beginDrag(at mouse: NSPoint = NSEvent.mouseLocation) {
        hoverWork?.cancel()
        formatBar.hide()
        mover.stop()
        root.pin = nil
        dragStartMouse = mouse
        dragStartFrame = panel.frame
        dragMoved = false
        dragMode = (note.dock != nil && !peeking) ? .tab : .free
    }

    /// Grabbing the colour dot shrinks the note to its tab under the pointer, so even a big note is easy to carry to an edge.
    func beginChipDrag(at mouse: NSPoint = NSEvent.mouseLocation) {
        hoverWork?.cancel()
        formatBar.hide()
        stopPeekWatch()
        mover.stop()
        if panel.firstResponder === textView { panel.makeFirstResponder(nil) }
        dragMode = .chip
        dragMoved = true
        peeking = false
        root.pin = .init(size: panel.frame.size, anchorRight: false)
        root.dockEdge = nil
        root.setMode(.tab, animated: true, duration: 0.14)
        move(to: chipFrame(mouse), duration: 0.3)
        updateDockHint(mouse)
    }

    /// The pointer holds the chip near its top, where the colour dot was.
    private func chipFrame(_ mouse: NSPoint) -> NSRect {
        let t = DockGeometry.tabSize
        return NSRect(x: mouse.x - t.width / 2, y: mouse.y - t.height + 14, width: t.width, height: t.height)
    }

    func continueDrag(at mouse: NSPoint = NSEvent.mouseLocation) {
        guard dragMode != .none else { return }
        let dx = mouse.x - dragStartMouse.x, dy = mouse.y - dragStartMouse.y
        if !dragMoved && hypot(dx, dy) < 3 { return }
        dragMoved = true

        switch dragMode {
        case .tab:
            guard let edge = note.dock else { return }
            let pulledOut = edge == .left ? dx : -dx
            if pulledOut > 40 {
                // Pulled away from the edge: become a free note under the pointer.
                let size = fullSize
                let f = NSRect(x: mouse.x - size.width / 2, y: mouse.y - size.height + headerHeight / 2, width: size.width, height: size.height)
                undock(to: f, animated: false)
                dragMode = .free
                dragStartMouse = mouse
                dragStartFrame = f
            } else {
                let visible = dockScreen().visibleFrame
                let y = min(max(dragStartFrame.minY + dy, visible.minY), visible.maxY - dragStartFrame.height)
                panel.setFrameOrigin(NSPoint(x: dragStartFrame.minX, y: y))
            }
        case .free:
            panel.setFrameOrigin(NSPoint(x: dragStartFrame.minX + dx, y: dragStartFrame.minY + dy))
            updateDockHint(mouse)
        case .chip:
            let f = chipFrame(mouse)
            if mover.isRunning { mover.retarget(f) } else { panel.setFrame(f, display: true) }
            updateDockHint(mouse)
        case .none:
            break
        }
    }

    func endDrag(at mouse: NSPoint = NSEvent.mouseLocation) {
        let mode = dragMode
        let candidate = mode == .none ? nil : dockCandidate(mouse)
        let centerY = dockCenterY(mouse)
        dragMode = .none
        preview.hide()
        if dragDimmed {
            dragDimmed = false
            Motion.fade(panel, to: opacity, duration: 0.12)
        }
        switch mode {
        case .tab:
            if dragMoved {
                note.dockY = Double(panel.frame.midY)
                save()
            } else {
                peek(focus: true)
            }
        case .free:
            guard dragMoved else { return }
            if let (edge, screen) = candidate {
                if peeking, note.dock == edge, note.dockScreen == screen.displayID {
                    // Moved up or down along its edge while open: stay open, snap back to the edge.
                    note.dockY = Double(panel.frame.maxY - DockGeometry.tabSize.height / 2)
                    save()
                    move(to: targetFrame(), duration: 0.3)
                } else {
                    dock(edge, screen: screen, centerY: centerY)
                }
            } else if note.dock != nil {
                undock(to: panel.frame, animated: false)
            } else {
                let f = panel.frame
                note.frame = Rect(NSRect(x: f.minX, y: f.maxY - fullSize.height, width: fullSize.width, height: fullSize.height))
                save()
            }
        case .chip:
            if let (edge, screen) = candidate {
                dock(edge, screen: screen, centerY: centerY)
            } else {
                expandChip(at: mouse)
            }
        case .none:
            break
        }
    }

    /// Dropped away from an edge: the chip opens back into the note, colour dot under the pointer.
    private func expandChip(at mouse: NSPoint) {
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let size = fullSize
        let f = DockGeometry.fit(NSRect(x: mouse.x - 15, y: mouse.y + headerHeight / 2 - size.height, width: size.width, height: size.height),
                                 in: screen.visibleFrame)
        note.dock = nil
        note.dockScreen = nil
        note.frame = Rect(f)
        root.dockEdge = nil
        root.pin = .init(size: size, anchorRight: false)
        root.setMode(.note, animated: true, duration: 0.2)
        save()
        move(to: targetFrame(), duration: 0.38) { [weak self] in self?.root.pin = nil }
    }

    // MARK: Resizing

    func beginResize() {
        formatBar.hide()
        mover.stop()
        root.pin = nil
        resizeStartMouse = NSEvent.mouseLocation
        resizeStartFrame = panel.frame
    }

    func continueResize() {
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - resizeStartMouse.x, dy = mouse.y - resizeStartMouse.y
        let start = resizeStartFrame
        let mirrored = note.dock == .right
        let w = max(DockGeometry.minNoteSize.width, start.width + (mirrored ? -dx : dx))
        let h = max(DockGeometry.minNoteSize.height, start.height - dy)
        let x = mirrored ? start.maxX - w : start.minX
        panel.setFrame(NSRect(x: x, y: start.maxY - h, width: w, height: h), display: true)
    }

    func endResize() {
        let f = panel.frame
        guard f.width >= DockGeometry.minNoteSize.width - 1, f.height >= DockGeometry.minNoteSize.height - 1 else { return }
        if note.dock != nil {
            note.frame.w = Double(f.width)
            note.frame.h = Double(f.height)
        } else {
            note.frame = Rect(f)
        }
        panel.invalidateShadow()
        save()
    }

    // Only a resize the user made counts, never one from an animation.
    func windowDidEndLiveResize(_ notification: Notification) {
        guard !mover.isRunning, root.pin == nil, !note.collapsed, root.mode == .note,
              note.dock == nil || peeking else { return }
        endResize()
    }

    // MARK: Text

    func textDidChange(_ notification: Notification) {
        note.text = textView.string
        note.pages[note.current].styles = textView.styleRuns
        refreshLabels()
        save()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        formatBar.update()
    }

    // MARK: Tabs

    private func rememberSelection() {
        selections[note.pages[note.current].id] = textView.selectedRange()
    }

    /// Puts the current tab's text in the editor.
    private func loadPage() {
        formatBar.hide()
        let text = note.text
        var typing = textView.typingAttributes
        NSAttributedString.Key.noteStyleKeys.forEach { typing[$0] = nil }
        textView.typingAttributes = typing
        textView.string = text
        textView.apply(note.pages[note.current].styles)
        let length = (text as NSString).length
        var sel = selections[note.pages[note.current].id] ?? NSRange(location: 0, length: 0)
        sel.location = min(sel.location, length)
        sel.length = min(sel.length, length - sel.location)
        textView.setSelectedRange(sel)
        textView.scrollRangeToVisible(sel)
        textView.undoManager?.removeAllActions()
        textView.needsDisplay = true
    }

    private func refreshPages() {
        root.card.pageBar.selected = note.current
        root.card.showsPages = note.pages.count > 1
        refreshLabels()
    }

    func selectPage(_ index: Int) {
        guard note.pages.indices.contains(index), index != note.current else { return }
        rememberSelection()
        note.current = index
        loadPage()
        refreshPages()
        save()
    }

    func cyclePage(_ step: Int) {
        let count = note.pages.count
        guard count > 1 else { return }
        selectPage((note.current + step + count) % count)
    }

    func newPage() {
        rememberSelection()
        note.pages.insert(NotePage(), at: note.current + 1)
        note.current += 1
        loadPage()
        refreshPages()
        save()
        reveal()
    }

    /// Takes a tab out of this note, keeping the one being shown (or its neighbour) selected.
    private func takePage(_ index: Int) -> NotePage {
        let wasCurrent = index == note.current
        if !wasCurrent { rememberSelection() }
        let currentID = note.pages[note.current].id
        let page = note.pages.remove(at: index)
        note.current = note.pages.firstIndex { $0.id == currentID } ?? min(index, note.pages.count - 1)
        selections[page.id] = nil
        if wasCurrent { loadPage() }
        refreshPages()
        save()
        return page
    }

    /// A tab with something in it goes to Recently Deleted, as a note of its own.
    func closePage(_ index: Int) {
        guard note.pages.count > 1, note.pages.indices.contains(index) else { return }
        let page = takePage(index)
        guard !page.isBlank else { return }
        closedPages.append((page, index, app?.trash(page, from: note)))
        if closedPages.count > 20 { closedPages.removeFirst() }
    }

    var canReopenPage: Bool { !closedPages.isEmpty }

    /// ⇧⌘T: brings back the last tab closed in this note, and takes it out of Recently Deleted.
    func reopenClosedPage() {
        while let last = closedPages.popLast() {
            if let id = last.trashID, let app, !app.untrash(id) { continue }
            rememberSelection()
            let at = min(last.index, note.pages.count)
            note.pages.insert(last.page, at: at)
            note.current = at
            loadPage()
            refreshPages()
            save()
            reveal()
            return
        }
        NSSound.beep()
    }

    func movePage(from: Int, to: Int) {
        guard from != to, note.pages.indices.contains(from), note.pages.indices.contains(to) else { return }
        let currentID = note.pages[note.current].id
        let page = note.pages.remove(at: from)
        note.pages.insert(page, at: to)
        note.current = note.pages.firstIndex { $0.id == currentID } ?? 0
        refreshPages()
        save()
    }

    /// Moves a tab out into a new note of its own.
    func detachPage(_ index: Int) {
        guard note.pages.count > 1, note.pages.indices.contains(index) else { return }
        let page = takePage(index)
        let f = panel.frame
        app?.makeNote(with: page, near: NSRect(x: f.minX, y: f.maxY - fullSize.height, width: fullSize.width, height: fullSize.height), color: note.color)
    }

    /// Moves a tab into another note. Moving a note's only tab moves the whole note, and this one goes away.
    func sendPage(_ index: Int, to target: UUID) {
        guard note.pages.indices.contains(index) else { return }
        if note.pages.count == 1 {
            let page = note.pages[0]
            app?.discard(self)
            app?.move(page, toNote: target)
        } else {
            app?.move(takePage(index), toNote: target)
        }
    }

    func receive(_ page: NotePage) {
        rememberSelection()
        note.pages.append(page)
        note.current = note.pages.count - 1
        loadPage()
        refreshPages()
        save()
    }

    // MARK: Menus and actions

    func toggleFloating() {
        note.floating.toggle()
        applyAppearance()
        save()
    }

    func close() { app?.closeNote(self) }

    private func item(_ title: String, _ action: Selector?, key: String = "", on: Bool = false, tag: Int = 0, object: Any? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.state = on ? .on : .off
        item.tag = tag
        item.representedObject = object
        return item
    }

    /// Other notes, newest first, for "open" and "move to" lists.
    private func otherNotesMenu(_ action: Selector, tag: Int = 0) -> [NSMenuItem] {
        let others = (app?.store.active ?? []).filter { $0.id != note.id }.sorted { $0.updated > $1.updated }
        return others.prefix(20).map { other in
            let entry = item(other.title, action, tag: tag, object: other.id)
            entry.image = other.color.swatchImage(diameter: 10)
            if !other.isOpen {
                entry.attributedTitle = NSAttributedString(string: other.title, attributes: [.foregroundColor: NSColor.secondaryLabelColor])
            }
            return entry
        }
    }

    func showColorMenu(from view: NSView) {
        let menu = NSMenu()
        for color in NoteColor.allCases {
            let entry = item(color.name, #selector(pickColor(_:)), on: color == note.color, object: color.rawValue)
            entry.image = color.swatchImage()
            menu.addItem(entry)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: view)
    }

    @objc private func pickColor(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let color = NoteColor(rawValue: raw) else { return }
        setColor(color)
    }

    func setColor(_ color: NoteColor) {
        note.color = color
        applyAppearance()
        save()
    }

    func showAddMenu(from view: NSView) {
        let menu = NSMenu()
        menu.addItem(item("New Tab", #selector(menuNewPage), key: "t"))
        menu.addItem(item("New Note", #selector(menuNewNote), key: "n"))
        let others = otherNotesMenu(#selector(menuOpenNote(_:)))
        if !others.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: "Open Another Note"))
            others.prefix(10).forEach(menu.addItem)
        }
        menu.addItem(.separator())
        let all = item("All Notes…", #selector(menuAllNotes), key: "o")
        all.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
        menu.addItem(all)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: view)
    }

    func pageMenu(for index: Int) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let several = note.pages.count > 1
        menu.addItem(item("New Tab", #selector(menuNewPage), key: "t"))
        menu.addItem(.separator())
        let detach = item("Move to New Note", #selector(menuDetachPage(_:)), tag: index)
        detach.isEnabled = several
        menu.addItem(detach)
        let others = otherNotesMenu(#selector(menuSendPage(_:)), tag: index)
        if !others.isEmpty {
            let sub = NSMenu()
            others.forEach(sub.addItem)
            let moveTo = item("Move to", nil)
            moveTo.submenu = sub
            menu.addItem(moveTo)
        }
        menu.addItem(.separator())
        let close = item("Close Tab", #selector(menuClosePage(_:)), key: index == note.current ? "w" : "", tag: index)
        close.isEnabled = several
        close.toolTip = "A tab with writing in it goes to Recently Deleted."
        menu.addItem(close)
        let reopen = item("Reopen Closed Tab", #selector(menuReopenPage), key: "T")
        reopen.isEnabled = canReopenPage
        menu.addItem(reopen)
        return menu
    }

    func showMoreMenu(from view: NSView) {
        let menu = NSMenu()
        menu.addItem(item("Float on Top", #selector(menuToggleFloating), on: note.floating))
        menu.addItem(item("Hide from Screen Sharing", #selector(menuToggleCapture), on: note.hiddenFromCapture))
        menu.addItem(.separator())
        menu.addItem(item("Checklist", #selector(menuChecklist), key: "l"))
        menu.addItem(item("New Tab", #selector(menuNewPage), key: "t"))
        if canReopenPage { menu.addItem(item("Reopen Closed Tab", #selector(menuReopenPage), key: "T")) }
        if note.dock == nil {
            menu.addItem(item(note.collapsed ? "Unfold" : "Fold", #selector(menuFold)))
            menu.addItem(item("Dock to Left Edge", #selector(menuDockLeft)))
            menu.addItem(item("Dock to Right Edge", #selector(menuDockRight)))
        } else {
            menu.addItem(item("Undock", #selector(menuUndock)))
        }
        let others = otherNotesMenu(#selector(menuSendPage(_:)), tag: note.current)
        if !others.isEmpty {
            let sub = NSMenu()
            others.forEach(sub.addItem)
            let moveTo = item(note.pages.count > 1 ? "Move This Tab to" : "Move Into Another Note", nil)
            moveTo.submenu = sub
            menu.addItem(moveTo)
        }
        menu.addItem(.separator())
        menu.addItem(item("Copy as Markdown", #selector(menuCopyMarkdown)))
        menu.addItem(item("Export as Markdown…", #selector(menuExport)))
        menu.addItem(.separator())
        menu.addItem(item("Delete Note", #selector(menuDelete)))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: view)
    }

    @objc private func menuNewPage() { newPage() }
    @objc private func menuNewNote() { app?.newNote() }
    @objc private func menuAllNotes() { app?.showNotesManager() }

    @objc private func menuOpenNote(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        app?.openNote(id)
    }

    @objc private func menuDetachPage(_ sender: NSMenuItem) { detachPage(sender.tag) }
    @objc private func menuClosePage(_ sender: NSMenuItem) { closePage(sender.tag) }
    @objc private func menuReopenPage() { reopenClosedPage() }

    @objc private func menuSendPage(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        sendPage(sender.tag, to: id)
    }

    @objc private func menuToggleFloating() { toggleFloating() }

    @objc private func menuToggleCapture() {
        note.hiddenFromCapture.toggle()
        applyAppearance()
        save()
    }

    @objc private func menuChecklist() {
        if panel.firstResponder !== textView { focusText() }
        textView.toggleChecklist()
    }

    @objc private func menuFold() { toggleCollapse() }
    @objc private func menuDockLeft() { dockFromMenu(.left) }
    @objc private func menuDockRight() { dockFromMenu(.right) }
    @objc private func menuUndock() { undockFromMenu() }

    @objc private func menuCopyMarkdown() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(NoteText.markdown(for: note), forType: .string)
    }

    @objc private func menuExport() { app?.exportNote(note) }
    @objc private func menuDelete() { app?.deleteNote(self) }
}
