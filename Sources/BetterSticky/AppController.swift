import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The menu bar app: owns the notes, the status menu, global shortcuts, backups and Settings.
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static private(set) weak var shared: AppController?

    let store = Store()
    lazy var backups = BackupManager(store: store)
    private var controllers: [UUID: NoteController] = [:]
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var notesWindow: NSWindow?
    private lazy var library = NotesLibraryModel(store: store)

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppController.shared = self
        if let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0 != .current }) {
            other.activate()
            NSApp.terminate(nil)
            return
        }
        buildMainMenu()
        buildStatusItem()
        store.purgeTrash()
        if store.isFirstLaunch {
            let visible = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
            store.upsert(.welcome(frame: Rect(x: Double(visible.maxX - 330), y: Double(visible.maxY - 300), w: 300, h: 250)))
            store.saveNow()
        }
        // Turn on "Open at login" the first time the app runs from Applications, unless the user already chose.
        if Bundle.main.bundlePath.hasPrefix("/Applications"), !UserDefaults.standard.bool(forKey: "loginItemDecided") {
            LoginItem.set(true)
            UserDefaults.standard.set(true, forKey: "loginItemDecided")
        }
        showAll()
        registerHotKeys()
        backups.start()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(prefsChanged), name: Prefs.didChange, object: nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.saveNow()
        backups.backupIfNeeded()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showAll()
        if !store.active.contains(where: \.isOpen) { newNote() }
        return false
    }

    @objc private func screensChanged() { controllers.values.forEach { $0.screensChanged() } }

    @objc private func prefsChanged() {
        controllers.values.forEach { $0.applyAppearance() }
        registerHotKeys()
    }

    private func registerHotKeys() {
        HotKeyCenter.shared.register(id: 1, shortcut: Prefs.shared.newNoteShortcut) { [weak self] in self?.newNote() }
        HotKeyCenter.shared.register(id: 2, shortcut: Prefs.shared.toggleShortcut) { [weak self] in self?.toggleAll() }
    }

    // MARK: Notes

    @objc func newNote() {
        let size = NSSize(width: 260, height: 230)
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        var frame = NSRect(x: mouse.x - 40, y: mouse.y - size.height + 13, width: size.width, height: size.height)
        frame = DockGeometry.fit(frame, in: screen.visibleFrame)
        while controllers.values.contains(where: { abs($0.panel.frame.minX - frame.minX) < 4 && abs($0.panel.frame.maxY - frame.maxY) < 4 }) {
            frame = DockGeometry.fit(frame.offsetBy(dx: 24, dy: -24), in: screen.visibleFrame)
            if frame.minY <= screen.visibleFrame.minY { break }
        }
        let note = Note(color: Prefs.shared.defaultColor, frame: Rect(frame))
        store.upsert(note)
        open(note, focus: true)
    }

    private func open(_ note: Note, focus: Bool) {
        var note = note
        if note.dock == nil {
            let fallback = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
            note.frame = Rect(DockGeometry.ensureReachable(note.frame.cg, screens: NSScreen.screens.map(\.visibleFrame), fallback: fallback))
        }
        if !note.isOpen { note.isOpen = true; store.upsert(note) }
        let controller = controllers[note.id] ?? NoteController(note: note, app: self)
        controllers[note.id] = controller
        controller.show(focus: focus)
    }

    func openNote(_ id: UUID, page: Int? = nil) {
        guard var note = store.note(id), note.deletedAt == nil else { return }
        if let controller = controllers[id] {
            if let page { controller.selectPage(page) }
            controller.show(focus: true)
            return
        }
        if let page, note.pages.indices.contains(page) {
            note.current = page
            store.upsert(note)
        }
        open(note, focus: true)
    }

    func closeNote(id: UUID) {
        if let controller = controllers[id] {
            closeNote(controller)
        } else if var note = store.note(id), note.isOpen {
            note.isOpen = false
            store.upsert(note)
        }
    }

    func deleteNote(id: UUID) {
        if let controller = controllers[id] {
            deleteNote(controller)
        } else if var note = store.note(id), note.deletedAt == nil {
            note.deletedAt = Date()
            note.isOpen = false
            store.upsert(note)
        }
    }

    func restoreNote(id: UUID) {
        guard var note = store.note(id), note.deletedAt != nil else { return }
        note.deletedAt = nil
        note.isOpen = true
        store.upsert(note)
        open(note, focus: true)
    }

    func deleteForever(id: UUID) {
        guard let note = store.note(id), note.deletedAt != nil else { return }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Delete “\(note.title)” for good?"
        alert.informativeText = "It can't be brought back after this (older daily backups still have it)."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        store.remove(id)
    }

    func setColor(id: UUID, _ color: NoteColor) {
        if let controller = controllers[id] {
            controller.setColor(color)
        } else if var note = store.note(id) {
            note.color = color
            store.upsert(note)
        }
    }

    /// The All Notes window: find, open, close, delete and restore notes, and open any tab.
    @objc func showNotesManager() {
        if notesWindow == nil {
            let actions = NotesActions(
                open: { [weak self] id, page in self?.openNote(id, page: page) },
                close: { [weak self] in self?.closeNote(id: $0) },
                delete: { [weak self] in self?.deleteNote(id: $0) },
                restore: { [weak self] in self?.restoreNote(id: $0) },
                deleteForever: { [weak self] in self?.deleteForever(id: $0) },
                setColor: { [weak self] in self?.setColor(id: $0, $1) },
                newNote: { [weak self] in self?.newNote() },
                emptyTrash: { [weak self] in self?.emptyTrash() })
            let window = NSWindow(contentViewController: NSHostingController(rootView: NotesManagerView(model: library, actions: actions)))
            window.title = "All Notes"
            window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
            window.isReleasedWhenClosed = false
            // Notes float, so this does too, or they would cover it.
            window.level = .floating
            window.hidesOnDeactivate = false
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.setContentSize(NSSize(width: 780, height: 520))
            window.center()
            window.setFrameAutosaveName("AllNotes")
            notesWindow = window
        }
        library.refreshNow()
        NSApp.activate()
        notesWindow?.makeKeyAndOrderFront(nil)
    }

    /// A new note holding one tab taken from another, placed just beside it.
    func makeNote(with page: NotePage, near frame: NSRect, color: NoteColor) {
        let screen = NSScreen.screens.first { $0.frame.intersects(frame) } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        let dx: CGFloat = frame.midX > visible.midX ? -28 : 28
        let f = DockGeometry.fit(frame.offsetBy(dx: dx, dy: -28), in: visible)
        let note = Note(pages: [page], color: color, frame: Rect(f))
        store.upsert(note)
        open(note, focus: true)
    }

    /// Adds a tab to another note and brings that note up.
    func move(_ page: NotePage, toNote id: UUID) {
        if let controller = controllers[id] {
            controller.receive(page)
            controller.show(focus: true)
        } else if var target = store.note(id) {
            target.pages.append(page)
            target.current = target.pages.count - 1
            target.isOpen = true
            target.updated = Date()
            store.upsert(target)
            open(target, focus: true)
        }
    }

    /// A closed tab with writing in it, kept in Recently Deleted as a note of its own.
    @discardableResult
    func trash(_ page: NotePage, from note: Note) -> UUID {
        var copy = Note(pages: [page], color: note.color, frame: note.frame)
        copy.deletedAt = Date()
        copy.isOpen = false
        store.upsert(copy)
        return copy.id
    }

    /// Takes a closed tab back out of Recently Deleted. False if it's no longer there (restored or emptied).
    func untrash(_ id: UUID) -> Bool {
        guard store.note(id)?.deletedAt != nil else { return false }
        store.remove(id)
        return true
    }

    /// Removes a note whose writing now lives in another note.
    func discard(_ controller: NoteController) {
        controller.teardown(animated: true)
        controllers[controller.id] = nil
        store.remove(controller.id)
    }

    func closeNote(_ controller: NoteController) {
        var note = controller.note
        controller.teardown(animated: true)
        controllers[note.id] = nil
        if note.isBlank {
            store.remove(note.id)
        } else {
            note.isOpen = false
            store.upsert(note)
        }
    }

    func deleteNote(_ controller: NoteController) {
        var note = controller.note
        controller.teardown(animated: true)
        controllers[note.id] = nil
        if note.isBlank {
            store.remove(note.id)
        } else {
            note.deletedAt = Date()
            note.isOpen = false
            store.upsert(note)
        }
    }

    @objc func toggleAll() {
        if controllers.values.contains(where: { $0.panel.isVisible }) {
            controllers.values.forEach { $0.hideWindow() }
        } else {
            showAll()
        }
    }

    func showAll() {
        for note in store.active where note.isOpen { open(note, focus: false) }
    }

    private func replaceAll(_ notes: [Note]) {
        controllers.values.forEach { $0.teardown() }
        controllers.removeAll()
        store.replaceAll(notes)
        showAll()
    }

    @objc private func openNoteItem(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let note = store.note(id) else { return }
        open(note, focus: true)
    }

    @objc private func restoreItem(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, var note = store.note(id) else { return }
        note.deletedAt = nil
        note.isOpen = true
        store.upsert(note)
        open(note, focus: true)
    }

    @objc func emptyTrash() {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Delete \(store.trash.count) notes for good?"
        alert.informativeText = "They can't be brought back after this (older daily backups still have them)."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        store.trash.forEach { store.remove($0.id) }
    }

    @objc private func arrangeStack() { arrange(tile: false) }
    @objc private func arrangeTile() { arrange(tile: true) }

    private func arrange(tile: Bool) {
        let visible = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let list = controllers.values.filter { $0.note.dock == nil && $0.panel.isVisible }.sorted { $0.note.created < $1.note.created }
        let cellW = list.map { $0.note.frame.cg.width }.max() ?? 260
        let cellH = list.map { $0.note.frame.cg.height }.max() ?? 230
        let columns = max(1, Int((visible.width - 24) / (cellW + 16)))
        for (i, controller) in list.enumerated() {
            let size = controller.note.frame.cg.size
            var origin: NSPoint
            if tile {
                let col = CGFloat(i % columns), row = CGFloat(i / columns)
                origin = NSPoint(x: visible.minX + 24 + col * (cellW + 16), y: visible.maxY - 24 - row * (cellH + 16) - size.height)
            } else {
                origin = NSPoint(x: visible.maxX - size.width - 24 - CGFloat(i) * 22, y: visible.maxY - size.height - 24 - CGFloat(i) * 30)
            }
            controller.setFrame(DockGeometry.fit(NSRect(origin: origin, size: size), in: visible), animated: true)
        }
    }

    // MARK: Export, backup and restore

    func exportNote(_ note: Note) {
        NSApp.activate()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = NoteText.fileName(for: note) + ".md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? NoteText.markdown(for: note).write(to: url, atomically: true, encoding: .utf8)
    }

    func exportAllMarkdown() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let stamp = Backups.dailyName(Date()).replacingOccurrences(of: Backups.prefix, with: "").replacingOccurrences(of: ".json", with: "")
        let dir = folder.appendingPathComponent("Better Sticky Notes \(stamp)", isDirectory: true)
        do {
            try Backups.exportMarkdown(store.active, to: dir)
            NSWorkspace.shared.activateFileViewerSelecting([dir])
        } catch {
            showError("Couldn't export the notes", error)
        }
    }

    func restore(from url: URL) {
        NSApp.activate()
        let notes: [Note]
        do { notes = try Store.decode(Data(contentsOf: url)) } catch {
            showError("That file isn't a Better Sticky backup", error)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Restore \(notes.filter { $0.deletedAt == nil }.count) notes from this backup?"
        alert.informativeText = "Your current notes are saved as a backup first, so you can switch back."
        alert.addButton(withTitle: "Restore")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        backups.snapshot(label: "before-restore")
        replaceAll(notes)
        backups.refresh()
    }

    func restoreFromFile() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.directoryURL = backups.localFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        restore(from: url)
    }

    func revealBackups() {
        try? FileManager.default.createDirectory(at: backups.localFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([backups.localFolder])
    }

    @objc private func backupNow() { backups.backupNow() }

    @objc func openKofi() { NSWorkspace.shared.open(Links.kofi) }

    private func showError(_ title: String, _ error: Error) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    // MARK: Settings

    @objc func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView(backups: backups, app: self)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Better Sticky Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        backups.refresh()
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: Menus

    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Better Sticky", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "Better Sticky")
        image?.isTemplate = true
        statusItem.button?.image = image
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, to target: NSMenu = menu, shortcut: Shortcut? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: shortcut?.key ?? "")
            if let shortcut { item.keyEquivalentModifierMask = shortcut.menuModifiers }
            item.target = self
            target.addItem(item)
            return item
        }

        _ = add("New Note", #selector(newNote), shortcut: Prefs.shared.newNoteShortcut)
        let anyVisible = controllers.values.contains { $0.panel.isVisible }
        _ = add(anyVisible ? "Hide All Notes" : "Show All Notes", #selector(toggleAll), shortcut: Prefs.shared.toggleShortcut)
        let manager = add("All Notes…", #selector(showNotesManager))
        manager.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
        manager.toolTip = "Find, open and manage every note and its tabs"
        menu.addItem(.separator())

        let notes = store.active.sorted { $0.updated > $1.updated }
        if notes.isEmpty {
            _ = add("No notes yet", nil)
        } else {
            menu.addItem(.sectionHeader(title: "Notes"))
            for note in notes.prefix(15) {
                let item = add(note.title, #selector(openNoteItem(_:)))
                item.image = note.color.swatchImage(diameter: 10)
                item.representedObject = note.id
                var tips: [String] = []
                if note.pages.count > 1 { tips.append("\(note.pages.count) tabs") }
                if !note.isOpen {
                    item.attributedTitle = NSAttributedString(string: item.title, attributes: [.foregroundColor: NSColor.secondaryLabelColor])
                    tips.append("Closed, click to open")
                } else if let edge = note.dock {
                    tips.append("Docked to the \(edge.rawValue) edge")
                }
                item.toolTip = tips.isEmpty ? nil : tips.joined(separator: " · ")
            }
            if notes.count > 15 {
                _ = add("All \(notes.count) Notes…", #selector(showNotesManager))
            }
        }
        menu.addItem(.separator())

        let arrange = NSMenu()
        _ = add("Stack", #selector(arrangeStack), to: arrange)
        _ = add("Tile", #selector(arrangeTile), to: arrange)
        add("Arrange", nil).submenu = arrange

        let trash = store.trash
        if !trash.isEmpty {
            let deleted = NSMenu()
            for note in trash.prefix(20) {
                let item = add(note.title, #selector(restoreItem(_:)), to: deleted)
                item.image = note.color.swatchImage(diameter: 10)
                item.representedObject = note.id
                item.toolTip = "Click to restore"
            }
            deleted.addItem(.separator())
            _ = add("Empty Recently Deleted…", #selector(emptyTrash), to: deleted)
            add("Recently Deleted", nil).submenu = deleted
        }
        menu.addItem(.separator())
        _ = add("Back Up Now", #selector(backupNow))
        let settings = add("Settings…", #selector(openSettings))
        settings.keyEquivalent = ","
        menu.addItem(.separator())
        let kofi = add("Support on Ko-fi", #selector(openKofi))
        kofi.image = NSImage(systemSymbolName: "heart.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [.systemPink]))
        let quit = NSMenuItem(title: "Quit Better Sticky", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }
}
