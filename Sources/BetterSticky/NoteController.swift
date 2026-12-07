import AppKit

/// A borderless panel that floats over other apps (full-screen ones included) without activating Better Sticky.
final class NotePanel: NSPanel {
    weak var controller: NoteController?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { orderFrontRegardless() }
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
                controller?.close()
                return true
            case "n":
                AppController.shared?.newNote()
                return true
            case "l":
                controller?.textView.toggleChecklist()
                return true
            default: break
            }
        } else if flags == [.command, .shift], key == "z" {
            if let undo = firstResponder?.undoManager, undo.canRedo { undo.redo() }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private func perform(_ action: Selector) -> Bool {
        firstResponder?.tryToPerform(action, with: nil) ?? false
    }
}

/// One sticky note on screen: its window, dragging, folding, docking to a screen edge, and saving.
final class NoteController: NSObject, NSWindowDelegate, NSTextViewDelegate {
    private(set) var note: Note
    let panel: NotePanel
    let root: NoteRootView
    weak var app: AppController?

    private(set) var peeking = false

    private enum DragMode { case none, free, tab }
    private var dragMode: DragMode = .none
    private var dragStartMouse = NSPoint.zero
    private var dragStartFrame = NSRect.zero
    private var dragMoved = false
    private var resizeStartMouse = NSPoint.zero
    private var resizeStartFrame = NSRect.zero
    private var hoverWork: DispatchWorkItem?
    private var peekTimer: Timer?
    private var outsideSince: Date?

    var id: UUID { note.id }
    var textView: NoteTextView { root.textView }
    var title: String { NoteText.title(note.text) }
    private var opacity: CGFloat { CGFloat(Prefs.shared.opacity) }
    private var animating = 0
    /// Never smaller than a usable note, so a bad size on disk repairs itself.
    private var fullSize: NSSize {
        NSSize(width: max(note.frame.cg.width, DockGeometry.minNoteSize.width),
               height: max(note.frame.cg.height, DockGeometry.minNoteSize.height))
    }

    init(note: Note, app: AppController) {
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
        textView.fontSize = CGFloat(Prefs.shared.fontSize)
        textView.string = note.text
        textView.restyle()
        textView.undoManager?.removeAllActions()
        refreshLabels()
        applyAppearance()
        root.dockEdge = note.dock
        root.collapsed = note.collapsed && note.dock == nil
        root.mode = note.dock == nil ? .note : .tab
        panel.setFrame(targetFrame(), display: false)
    }

    // MARK: Showing

    func show(focus: Bool) {
        if !panel.isVisible {
            panel.setFrame(targetFrame(), display: true)
            panel.orderFrontRegardless()
            DispatchQueue.main.async { self.panel.invalidateShadow() }
        } else {
            panel.orderFrontRegardless()
        }
        guard focus else { return }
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
        stopPeekWatch()
        hoverWork?.cancel()
        panel.orderOut(nil)
    }

    func teardown() {
        hideWindow()
        textView.delegate = nil
        panel.delegate = nil
        panel.controller = nil
        root.controller = nil
        panel.close()
    }

    func applyAppearance() {
        root.color = note.color
        root.header.pinned = note.floating
        panel.level = note.floating ? .floating : .normal
        panel.sharingType = note.hiddenFromCapture ? .none : .readOnly
        panel.alphaValue = opacity
        textView.fontSize = CGFloat(Prefs.shared.fontSize)
    }

    private func refreshLabels() {
        root.header.update(title: title, progress: NoteText.progress(note.text))
        root.tab.title = title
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
        animate(to: targetFrame(), animated: animated)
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

    private func animate(to frame: NSRect, animated: Bool = true, completion: (() -> Void)? = nil) {
        animating += 1
        let finish = { [weak self] in
            guard let self else { return }
            self.animating -= 1
            self.root.layoutContent()
            self.panel.invalidateShadow()
            completion?()
        }
        guard animated, panel.isVisible else {
            panel.setFrame(frame, display: true)
            finish()
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            ctx.allowsImplicitAnimation = true
            panel.animator().setFrame(frame, display: true)
        }, completionHandler: finish)
    }

    /// Called when screens are added, removed or rearranged.
    func screensChanged() {
        if note.dock == nil {
            let fallback = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
            let fixed = DockGeometry.ensureReachable(note.frame.cg, screens: NSScreen.screens.map(\.visibleFrame), fallback: fallback)
            if fixed != note.frame.cg { note.frame = Rect(fixed); save() }
        }
        panel.setFrame(targetFrame(), display: true)
        root.layoutContent()
        panel.invalidateShadow()
    }

    // MARK: Folding

    func toggleCollapse() {
        guard note.dock == nil else { return }
        note.collapsed.toggle()
        root.collapsed = note.collapsed
        save()
        animate(to: targetFrame())
    }

    // MARK: Docking

    func dock(_ edge: DockEdge, screen: NSScreen, centerY: CGFloat) {
        note.dock = edge
        note.dockScreen = screen.displayID
        note.dockY = Double(centerY)
        peeking = false
        stopPeekWatch()
        panel.makeFirstResponder(nil)
        root.contentHidden = true
        root.dockEdge = edge
        save()
        animate(to: targetFrame()) { [weak self] in
            guard let self, self.note.dock != nil, !self.peeking else { return }
            self.root.mode = .tab
            self.root.contentHidden = false
            // Still under the pointer after docking: wait until it leaves before a hover can open it again.
        }
    }

    func undock(to frame: NSRect, animated: Bool) {
        note.dock = nil
        note.dockScreen = nil
        note.collapsed = false
        note.frame = Rect(NSRect(origin: frame.origin, size: fullSize))
        peeking = false
        stopPeekWatch()
        root.dockEdge = nil
        root.collapsed = false
        root.mode = .note
        root.contentHidden = false
        save()
        animate(to: targetFrame(), animated: animated)
    }

    func dockFromMenu(_ edge: DockEdge) {
        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let top = panel.frame.maxY
        dock(edge, screen: screen, centerY: top - DockGeometry.tabSize.height / 2)
    }

    func undockFromMenu() {
        guard let edge = note.dock else { return }
        let visible = dockScreen().visibleFrame
        var f = DockGeometry.peekFrame(size: fullSize, edge, centerY: note.dockY, in: visible)
        f.origin.x += edge == .left ? 24 : -24
        root.contentHidden = false
        root.mode = .note
        undock(to: f, animated: true)
    }

    func peek(focus: Bool) {
        guard note.dock != nil else { return }
        hoverWork?.cancel()
        if peeking {
            if focus { focusText() }
            return
        }
        peeking = true
        root.mode = .note
        root.contentHidden = true
        panel.orderFrontRegardless()
        animate(to: targetFrame()) { [weak self] in
            guard let self, self.peeking else { return }
            self.root.contentHidden = false
            if focus { self.focusText() }
        }
        startPeekWatch()
    }

    func retract() {
        guard note.dock != nil, peeking, dragMode == .none else { return }
        peeking = false
        stopPeekWatch()
        root.contentHidden = true
        animate(to: targetFrame()) { [weak self] in
            guard let self, self.note.dock != nil, !self.peeking else { return }
            self.root.mode = .tab
            self.root.contentHidden = false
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
        peekTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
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
        let inside = panel.frame.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation)
        if inside || panel.isKeyWindow || dragMode != .none || NSEvent.pressedMouseButtons != 0 {
            outsideSince = nil
            return
        }
        if let since = outsideSince {
            if Date().timeIntervalSince(since) > 0.45 { retract() }
        } else {
            outsideSince = Date()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if peeking { outsideSince = nil }
    }

    /// Which edge a drag would dock to if dropped now.
    private func dockCandidate() -> (DockEdge, NSScreen)? {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(mouse) }) else { return nil }
        let frames = NSScreen.screens.map(\.frame)
        let f = panel.frame
        let visible = screen.visibleFrame
        if DockGeometry.isOuterEdge(.left, of: screen.frame, among: frames),
           mouse.x <= screen.frame.minX + 12 || f.minX <= visible.minX - 40 || (note.dock == .left && f.minX <= visible.minX + 24) {
            return (.left, screen)
        }
        if DockGeometry.isOuterEdge(.right, of: screen.frame, among: frames),
           mouse.x >= screen.frame.maxX - 12 || f.maxX >= visible.maxX + 40 || (note.dock == .right && f.maxX >= visible.maxX - 24) {
            return (.right, screen)
        }
        return nil
    }

    // MARK: Dragging

    func beginDrag() {
        hoverWork?.cancel()
        dragStartMouse = NSEvent.mouseLocation
        dragStartFrame = panel.frame
        dragMoved = false
        dragMode = (note.dock != nil && !peeking) ? .tab : .free
    }

    func continueDrag() {
        guard dragMode != .none else { return }
        let mouse = NSEvent.mouseLocation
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
                note.dock = nil
                note.dockScreen = nil
                note.collapsed = false
                note.frame = Rect(f)
                peeking = false
                stopPeekWatch()
                root.dockEdge = nil
                root.collapsed = false
                root.mode = .note
                root.contentHidden = false
                panel.setFrame(f, display: true)
                root.layoutContent()
                panel.invalidateShadow()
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
            panel.alphaValue = dockCandidate() != nil ? min(opacity, 0.55) : opacity
        case .none:
            break
        }
    }

    func endDrag() {
        let mode = dragMode
        dragMode = .none
        panel.alphaValue = opacity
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
            if let (edge, screen) = dockCandidate() {
                if peeking, note.dock == edge, note.dockScreen == screen.displayID {
                    // Moved up or down along its edge while open: stay open, snap back to the edge.
                    note.dockY = Double(panel.frame.maxY - DockGeometry.tabSize.height / 2)
                    save()
                    animate(to: targetFrame())
                } else {
                    let centerY = min(NSEvent.mouseLocation.y, panel.frame.maxY - DockGeometry.tabSize.height / 2)
                    dock(edge, screen: screen, centerY: centerY)
                }
            } else if note.dock != nil {
                undock(to: panel.frame, animated: false)
            } else {
                let f = panel.frame
                note.frame = Rect(NSRect(x: f.minX, y: f.maxY - fullSize.height, width: fullSize.width, height: fullSize.height))
                save()
            }
        case .none:
            break
        }
    }

    // MARK: Resizing

    func beginResize() {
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

    // Only a resize the user made counts: the docking and folding animations end with this too.
    func windowDidEndLiveResize(_ notification: Notification) {
        guard animating == 0, !note.collapsed, root.mode == .note, !root.contentHidden,
              note.dock == nil || peeking else { return }
        endResize()
    }

    // MARK: Text

    func textDidChange(_ notification: Notification) {
        note.text = textView.string
        refreshLabels()
        save()
    }

    // MARK: Menus and actions

    func toggleFloating() {
        note.floating.toggle()
        applyAppearance()
        save()
    }

    func close() { app?.closeNote(self) }

    func showColorMenu(from view: NSView) {
        let menu = NSMenu()
        for color in NoteColor.allCases {
            let item = NSMenuItem(title: color.name, action: #selector(pickColor(_:)), keyEquivalent: "")
            item.target = self
            item.image = color.swatchImage()
            item.representedObject = color.rawValue
            item.state = color == note.color ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: view)
    }

    @objc private func pickColor(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let color = NoteColor(rawValue: raw) else { return }
        note.color = color
        applyAppearance()
        save()
    }

    func showMoreMenu(from view: NSView) {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, key: String = "", on: Bool = false) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            item.state = on ? .on : .off
            menu.addItem(item)
        }
        add("Float on Top", #selector(menuToggleFloating), on: note.floating)
        add("Hide from Screen Sharing", #selector(menuToggleCapture), on: note.hiddenFromCapture)
        menu.addItem(.separator())
        add("Checklist", #selector(menuChecklist), key: "l")
        if note.dock == nil {
            add(note.collapsed ? "Unfold" : "Fold", #selector(menuFold))
            add("Dock to Left Edge", #selector(menuDockLeft))
            add("Dock to Right Edge", #selector(menuDockRight))
        } else {
            add("Undock", #selector(menuUndock))
        }
        menu.addItem(.separator())
        add("Copy as Markdown", #selector(menuCopyMarkdown))
        add("Export as Markdown…", #selector(menuExport))
        menu.addItem(.separator())
        add("Delete Note", #selector(menuDelete))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: view)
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
        NSPasteboard.general.setString(NoteText.toMarkdown(note.text), forType: .string)
    }

    @objc private func menuExport() { app?.exportNote(note) }
    @objc private func menuDelete() { app?.deleteNote(self) }
}
