import AppKit
import AVFoundation
import SwiftUI
import XCTest
@testable import BetterSticky

/// Renders the screenshots and the demo video from the app's real views, without touching the screen.
///     BS_MARKETING_OUT=/path/to/folder swift test --filter MarketingRender
/// Skipped in normal test runs.
final class MarketingRender: XCTestCase {
    private var out: URL!
    private var controllers: [NoteController] = []
    private var windows: [NSWindow] = []

    override func tearDown() {
        controllers.forEach { $0.teardown() }
        windows.forEach { $0.orderOut(nil) }
    }

    func testRenderEverything() throws {
        guard let path = ProcessInfo.processInfo.environment["BS_MARKETING_OUT"] else {
            throw XCTSkip("Set BS_MARKETING_OUT to render screenshots and the video.")
        }
        out = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let only = ProcessInfo.processInfo.environment["BS_MARKETING_ONLY"] ?? "stills,video"

        if only.contains("stills") {
            try renderStills(dark: false)
            try renderStills(dark: true)
        }
        if only.contains("video") {
            try renderVideo()
        }
    }

    // MARK: Building real notes

    private func appearance(_ dark: Bool) -> NSAppearance { NSAppearance(named: dark ? .darkAqua : .aqua)! }

    private func note(_ pages: [String], color: NoteColor, size: NSSize, current: Int = 0, dark: Bool = false) -> NoteController {
        var n = Note(pages: pages.map { NotePage(text: $0) }, color: color,
                     frame: Rect(NSRect(x: 200, y: 200, width: size.width, height: size.height)))
        n.current = current
        let c = NoteController(note: n, app: nil)
        c.panel.appearance = appearance(dark)
        c.panel.ignoresMouseEvents = true
        c.panel.alphaValue = 0
        c.panel.orderFrontRegardless()      // on screen but invisible, so it can hold a selection like a real note
        controllers.append(c)
        return c
    }

    private func setText(_ c: NoteController, _ text: String) {
        c.textView.string = text
        c.textView.restyle()
        c.textDidChange(Notification(name: NSText.didChangeNotification))
    }

    private func select(_ c: NoteController, _ word: String) {
        let r = (c.textView.string as NSString).range(of: word)
        c.panel.makeKey()
        c.panel.makeFirstResponder(c.textView)
        c.textView.setSelectedRange(r)
    }

    private func clearSelection(_ c: NoteController) {
        c.textView.setSelectedRange(NSRange(location: 0, length: 0))
        c.panel.makeFirstResponder(nil)
    }

    private func pump(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// The note as it is drawn, at the screen's pixel density.
    private func snap(_ view: NSView) -> NSImage {
        view.layoutSubtreeIfNeeded()
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        return image
    }

    private func snapNote(_ c: NoteController, hover: Bool = false) -> NSImage {
        c.root.card.header.setHover(hover)
        pump(0.25)
        return snap(c.root)
    }

    /// The docked tab, and the note as it looks when slid out of that edge.
    private func dockImages(_ c: NoteController, edge: DockEdge) -> (tab: NSImage, open: NSImage) {
        let full = c.panel.frame
        c.root.dockEdge = edge
        c.root.setMode(.note, animated: false)
        c.root.layoutChildren()
        let open = snap(c.root)
        c.root.setMode(.tab, animated: false)
        c.panel.setFrame(NSRect(origin: full.origin, size: DockGeometry.tabSize), display: true)
        c.root.layoutChildren()
        let tab = snap(c.root)
        c.root.dockEdge = nil
        c.root.setMode(.note, animated: false)
        c.panel.setFrame(full, display: true)
        c.root.layoutChildren()
        return (tab, open)
    }

    /// The format bar shown over the note's selection: its image, and where it sits relative to the note's top-left.
    private func formatBar(_ c: NoteController) -> (NSImage, CGPoint)? {
        c.formatBar.present(force: true)
        pump(0.2)
        guard let frame = c.formatBar.frame, let view = c.formatBar.contentView else { return nil }
        let image = snap(view)
        let n = c.panel.frame
        let offset = CGPoint(x: frame.minX - n.minX, y: frame.maxY - n.maxY)   // from the note's top-left, y up
        c.formatBar.hide()
        return (image, offset)
    }

    private func managerImage(dark: Bool, notes: [Note], select id: UUID?) -> NSImage {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bs-render-\(UUID().uuidString)")
        let store = Store(folder: folder)
        notes.forEach(store.upsert)
        let model = NotesLibraryModel(store: store)
        let none: (UUID) -> Void = { _ in }
        let actions = NotesActions(open: { _, _ in }, close: none, delete: none, restore: none, deleteForever: none,
                                   setColor: { _, _ in }, newNote: {}, emptyTrash: {})
        let host = NSHostingController(rootView: NotesManagerView(model: model, actions: actions))
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.title = "All Notes"
        window.appearance = appearance(dark)
        window.setContentSize(NSSize(width: 780, height: 500))
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.center()
        window.orderFrontRegardless()
        windows.append(window)
        pump(0.6)
        // The frame view includes the title bar.
        let frameView = window.contentView!.superview!
        let image = snap(frameView)
        window.orderOut(nil)
        try? FileManager.default.removeItem(at: folder)
        return image
    }

    // MARK: Demo content

    private let today = """
    Launch day
    ☑ Write the announcement
    ☐ Record the demo
    ☐ Post it everywhere
    ☐ Reply to everyone
    """
    private let ideas = """
    Ideas
    • Dark mode screenshots
    • Short video for X
    • Ask for feedback
    """
    private let reading = """
    Reading list
    • Shape Up
    • The Design of Everyday Things
    • Make Time
    """
    private let call = """
    Call with Sam
    Ship the new onboarding by Friday
    Budget approved: $4,200
    Ask about the icon set
    """

    private func sampleLibrary() -> [Note] {
        func n(_ pages: [String], _ color: NoteColor, open: Bool = true, dock: DockEdge? = nil, deleted: Bool = false, ago: TimeInterval) -> Note {
            var note = Note(pages: pages.map { NotePage(text: $0) }, color: color, frame: Rect(x: 0, y: 0, w: 280, h: 230))
            note.isOpen = open
            note.dock = dock
            note.deletedAt = deleted ? Date(timeIntervalSinceNow: -ago) : nil
            note.updated = Date(timeIntervalSinceNow: -ago)
            note.created = Date(timeIntervalSinceNow: -ago - 86_400 * 3)
            return note
        }
        return [
            n([today, ideas, "Groceries\n☐ Oat milk\n☐ Coffee beans\n☐ Lemons"], .yellow, ago: 60 * 4),
            n([call], .pink, ago: 60 * 35),
            n([reading], .green, dock: .right, ago: 3600 * 3),
            n(["Wi-Fi at the studio\nNetwork: Studio-5G"], .blue, open: false, ago: 86_400 * 2),
            n(["Gift ideas\n• Film camera for Alex\n• Plant for Mum"], .purple, open: false, ago: 86_400 * 6),
            n(["Trip to Lisbon\n☐ Book flights\n☐ Pack charger", "Places\n• Time Out Market\n• LX Factory"], .orange, dock: .right, ago: 86_400 * 9),
            n(["Workout plan\nMon: run\nWed: gym\nFri: swim"], .gray, open: false, ago: 86_400 * 15)
        ]
    }

    // MARK: Stills

    private func renderStills(dark: Bool) throws {
        let suffix = dark ? "-dark" : ""
        let main = note([today, ideas, "Groceries\n☐ Oat milk\n☐ Coffee beans"], color: .yellow, size: NSSize(width: 300, height: 232), dark: dark)
        let pink = note([call], color: .pink, size: NSSize(width: 290, height: 170), dark: dark)
        let tv = pink.textView
        func style(_ word: String, _ change: (NoteTextView) -> Void) {
            tv.setSelectedRange((tv.string as NSString).range(of: word))
            change(tv)
        }
        pink.panel.makeKey()
        pink.panel.makeFirstResponder(tv)
        style("new onboarding") { $0.toggle(.bold) }
        style("$4,200") { $0.toggle(.bold); $0.setTextColor(.green); $0.stepSize(1) }
        style("icon set") { $0.toggle(.italic); $0.setTextColor(.purple) }
        style("Friday") { $0.toggle(.underline); $0.setTextColor(.red) }
        select(pink, "Sam")
        let bar = formatBar(pink)
        select(pink, "Sam")
        let pinkImage = snap(pink.root)
        clearSelection(pink)

        let green = note([reading], color: .green, size: NSSize(width: 260, height: 160), dark: dark)
        let greenDock = dockImages(green, edge: .right)
        let blue = note(["Meeting notes\nTuesday 10:00"], color: .blue, size: NSSize(width: 260, height: 200), dark: dark)
        let orange = note(["Trip to Lisbon\n☐ Book flights"], color: .orange, size: NSSize(width: 260, height: 200), dark: dark)
        let blueTab = dockImages(blue, edge: .right).tab
        let orangeTab = dockImages(orange, edge: .right).tab
        let mainImage = snapNote(main, hover: true)
        main.root.card.header.setHover(false)
        var folded = Note(pages: [NotePage(text: "Weekend\n☐ Call Mum\n☐ Farmers market")], color: .purple,
                          frame: Rect(NSRect(x: 200, y: 200, width: 250, height: 160)))
        folded.collapsed = true
        let foldedNote = NoteController(note: folded, app: nil)
        foldedNote.panel.appearance = appearance(dark)
        controllers.append(foldedNote)
        let foldedImage = snap(foldedNote.root)

        // Hero: a whole desktop.
        let size = CGSize(width: 1440, height: 900)
        let hero = drawImage(size: size, scale: 2) { ctx in
            Backdrop.desktop(ctx, size: size, dark: dark)
            Backdrop.appWindow(ctx, CGRect(x: 110, y: 110, width: 860, height: 640), dark: dark)
            Backdrop.menuBar(ctx, size: size, dark: dark)
            card(mainImage, at: CGPoint(x: 230, y: 690), ctx: ctx)
            card(foldedImage, at: CGPoint(x: 600, y: 690), ctx: ctx)
            card(pinkImage, at: CGPoint(x: 640, y: 420), ctx: ctx)
            if let (barImage, offset) = bar {
                card(barImage, at: CGPoint(x: 640 + offset.x, y: 420 + offset.y), ctx: ctx, radius: 9, plate: dark ? NSColor(white: 0.2, alpha: 0.96) : NSColor(white: 0.97, alpha: 0.97))
            }
            let edge = size.width
            // Docked notes keep square corners on the screen edge: their images already have the right shape.
            card(greenDock.open, at: CGPoint(x: edge - greenDock.open.size.width, y: 760), ctx: ctx, radius: 0)
            card(blueTab, at: CGPoint(x: edge - 20, y: 560), ctx: ctx, radius: 0)
            card(orangeTab, at: CGPoint(x: edge - 20, y: 450), ctx: ctx, radius: 0)
        }
        try save(hero, "hero\(suffix).png")

        // Close-ups for the post: crops of the hero at the same pixel density.
        try save(crop(hero, CGRect(x: 190, y: 420, width: 380, height: 310)), "tabs\(suffix).png")
        try save(crop(hero, CGRect(x: 545, y: 210, width: 455, height: 310)), "format\(suffix).png")
        try save(crop(hero, CGRect(x: 1040, y: 380, width: 400, height: 430)), "dock\(suffix).png")

        // All Notes window on the desktop.
        let library = sampleLibrary()
        let manager = managerImage(dark: dark, notes: library, select: library.first?.id)
        let msize = CGSize(width: 1100, height: 720)
        let managerShot = drawImage(size: msize, scale: 2) { ctx in
            Backdrop.desktop(ctx, size: msize, dark: dark)
            Backdrop.menuBar(ctx, size: msize, dark: dark)
            card(manager, at: CGPoint(x: (msize.width - manager.size.width) / 2, y: msize.height - 80), ctx: ctx, radius: 11)
        }
        try save(managerShot, "all-notes\(suffix).png")

        if !dark {
            try renderSocial(hero: hero)
        }
        controllers.forEach { $0.teardown() }
        controllers.removeAll()
    }

    /// 1280×640 for GitHub's social preview, and 1600×900 for the top of the Medium post.
    private func renderSocial(hero: NSImage) throws {
        let icon = appIcon()
        for (name, size) in [("social-preview.png", CGSize(width: 1280, height: 640)), ("cover.png", CGSize(width: 1600, height: 900))] {
            let image = drawImage(size: size, scale: 1) { ctx in
                Backdrop.cream(ctx, size: size)
                // The hero, tilted slightly off the right side.
                let h = size.height * 0.92
                let w = h * 1440 / 900
                ctx.saveGState()
                ctx.translateBy(x: size.width * 0.47, y: size.height * 0.06)
                ctx.rotate(by: 0.035)
                let rect = CGRect(x: 0, y: 0, width: w, height: h)
                ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: NSColor.black.withAlphaComponent(0.3).cgColor)
                NSBezierPath(roundedRect: rect, xRadius: 18, yRadius: 18).addClip()
                hero.draw(in: rect)
                ctx.restoreGState()

                let left = size.width * 0.07
                let unit = size.height / 640
                icon.draw(in: CGRect(x: left - 10 * unit, y: size.height * 0.62, width: 112 * unit, height: 112 * unit))
                Text.draw("Better Sticky", at: CGPoint(x: left, y: size.height * 0.47), size: 64 * unit, weight: .bold, color: Ink.dark)
                Text.draw("Sticky notes that stay on top\nand tuck into the screen edge.", at: CGPoint(x: left, y: size.height * 0.30),
                          size: 30 * unit, weight: .medium, color: Ink.mid, lineSpacing: 6 * unit)
                Text.draw("Free · Open source · macOS 14+", at: CGPoint(x: left, y: size.height * 0.16), size: 22 * unit, weight: .semibold, color: Ink.accent)
            }
            try save(image, name)
        }
    }

    // MARK: Video

    private func renderVideo() throws {
        let fps = 60
        let total = 25.0
        let canvas = CGSize(width: 960, height: 540)   // points; drawn at 2× into 1920×1080
        let url = out.appendingPathComponent("better-sticky-demo.mp4")
        try? FileManager.default.removeItem(at: url)
        let film = try Film(url: url, pixels: CGSize(width: 1920, height: 1080), fps: fps)

        let director = Director(canvas: canvas, render: self)
        var gifFrames: [CGImage] = []
        let frames = Int(total * Double(fps))
        for i in 0..<frames {
            let t = Double(i) / Double(fps)
            let image = try film.frame(at: i) { ctx in director.draw(t: t, ctx: ctx) }
            // A short loop of the docking scene for the README, at 25 fps.
            if t >= 14.9, t < 19.3, i % 2 == 0, gifFrames.count < 130, let image {
                gifFrames.append(image)
            }
        }
        try film.finish()
        Prefs.shared.fontSize = 14
        try writeGIF(gifFrames, to: out.appendingPathComponent("dock.gif"), width: 720, delay: 2.0 / Double(fps))
        controllers.forEach { $0.teardown() }
        controllers.removeAll()
    }

    /// Plans every scene of the video and draws any moment of it.
    private final class Director {
        let canvas: CGSize
        unowned let render: MarketingRender
        let c: NoteController
        let noteSize = NSSize(width: 380, height: 290)
        var noteOrigin: CGPoint { CGPoint(x: 290, y: 425) }   // top-left of the note, y up
        var cache: [String: NSImage] = [:]
        var bar: (NSImage, CGPoint)?
        var dock: (tab: NSImage, open: NSImage)?
        var manager: NSImage?
        let icon: NSImage

        init(canvas: CGSize, render: MarketingRender) {
            self.canvas = canvas
            self.render = render
            // Bigger text than on a real desktop, so it reads on a phone.
            Prefs.shared.fontSize = 19
            c = render.note([""], color: .yellow, size: noteSize)
            icon = render.appIcon()
        }

        // Typing, as a function of time.
        let typed = """
        Launch day
        ☐ Write the announcement
        ☐ Record the demo
        ☐ Post it everywhere
        """
        let ideas = "Ideas\n• Dark mode screenshots\n• Short video for X"

        func noteImage(_ key: String, hover: Bool = false, _ setup: () -> Void) -> NSImage {
            if let image = cache[key] { return image }
            setup()
            let image = render.snapNote(c, hover: hover)
            cache[key] = image
            return image
        }

        func draw(t: Double, ctx: CGContext) {
            switch t {
            case ..<2.8:
                titleCard(t, ctx)
                if t > 2.4 { desktopFadeIn(t, ctx) }
            case ..<21.6:
                desktop(t, ctx)
                if t > 21.2 { endCard(t - 21.2, ctx, fadeIn: true) }
            default:
                endCard(t - 21.2, ctx, fadeIn: false)
            }
        }

        private func desktopFadeIn(_ t: Double, _ ctx: CGContext) {
            ctx.saveGState()
            ctx.setAlpha(CGFloat(Ease.out((t - 2.4) / 0.4)))
            desktop(t, ctx)
            ctx.restoreGState()
        }

        // MARK: Title and end

        private func titleCard(_ t: Double, _ ctx: CGContext) {
            Backdrop.cream(ctx, size: canvas)
            let s = Motion.spring(min(1, max(0, (t - 0.15) / 0.9)))
            let size = 150 * (0.7 + 0.3 * s)
            ctx.saveGState()
            ctx.setAlpha(CGFloat(min(1, s * 1.4)))
            icon.draw(in: CGRect(x: (canvas.width - size) / 2, y: 250 + (150 - size) / 2, width: size, height: size))
            ctx.restoreGState()
            let a = Ease.out((t - 0.55) / 0.6)
            Text.center("Better Sticky", y: 200 - 14 * (1 - a), size: 52, weight: .bold, color: Ink.dark.withAlphaComponent(a), width: canvas.width)
            let b = Ease.out((t - 0.95) / 0.6)
            Text.center("Sticky notes that stay on top of everything.", y: 150 - 10 * (1 - b), size: 24, weight: .medium,
                        color: Ink.mid.withAlphaComponent(b), width: canvas.width)
        }

        private func endCard(_ local: Double, _ ctx: CGContext, fadeIn: Bool) {
            ctx.saveGState()
            if fadeIn { ctx.setAlpha(CGFloat(Ease.out(local / 0.4))) }
            Backdrop.cream(ctx, size: canvas)
            let s = Motion.spring(min(1, max(0, local / 0.9)))
            let size = 112 * (0.8 + 0.2 * s)
            icon.draw(in: CGRect(x: (canvas.width - size) / 2, y: 318 + (112 - size) / 2, width: size, height: size))
            Text.center("Better Sticky", y: 262, size: 46, weight: .bold, color: Ink.dark, width: canvas.width)
            let a = Ease.out((local - 0.3) / 0.5)
            Text.center("Free and open source · macOS 14 or later", y: 218, size: 22, weight: .medium, color: Ink.mid.withAlphaComponent(a), width: canvas.width)
            let b = Ease.out((local - 0.6) / 0.5)
            Pill.draw("github.com/Hiteshldt/better-sticky", center: CGPoint(x: canvas.width / 2, y: 150), size: 22, alpha: b, ctx: ctx)
            let k = Ease.out((local - 0.9) / 0.5)
            Text.center("♥ ko-fi.com/hiteshgupta", y: 92, size: 17, weight: .semibold, color: Ink.accent.withAlphaComponent(k), width: canvas.width)
            ctx.restoreGState()
        }

        // MARK: The desktop scenes

        private func caption(_ t: Double, _ ctx: CGContext) {
            let captions: [(Double, Double, String)] = [
                (3.0, 7.3, "Jot it down. It floats over every app."),
                (7.5, 10.7, "Tabs inside one note."),
                (10.9, 14.5, "Make the important bits stand out."),
                (14.7, 19.3, "Tuck it into the edge of the screen."),
                (19.5, 21.6, "Every note, one place.")
            ]
            for (start, end, text) in captions where t >= start && t < end {
                let a = min(Ease.out((t - start) / 0.35), Ease.out((end - t) / 0.3))
                let rise = 8 * (1 - Ease.out((t - start) / 0.4))
                Text.center(text, y: 470 - rise, size: 30, weight: .bold, color: NSColor.white.withAlphaComponent(a),
                            width: canvas.width, shadow: true)
            }
        }

        private func desktop(_ t: Double, _ ctx: CGContext) {
            Backdrop.desktop(ctx, size: canvas, dark: false)
            Backdrop.appWindow(ctx, CGRect(x: 110, y: 50, width: 560, height: 360), dark: false)
            Backdrop.menuBar(ctx, size: canvas, dark: false, compact: true)
            caption(t, ctx)

            var cursor: CGPoint?
            var keycap: (String, Double)?

            if t < 14.7 {
                // Scenes 2–4: the note in place, being written in, getting tabs and formatting.
                let image: NSImage
                var barState: (Double, String)?
                switch t {
                case ..<7.4:
                    let p = min(1, max(0, (t - 3.3) / 3.0))
                    let count = Int(Double(typed.count) * p)
                    let text = String(typed.prefix(count))
                    let checked = t > 6.75
                    let shown = checked ? text.replacingOccurrences(of: "☐ Write", with: "☑ Write") : text
                    image = noteImage("type-\(count)-\(checked)") {
                        render.setText(c, shown)
                        c.textView.setSelectedRange(NSRange(location: (shown as NSString).length, length: 0))
                    }
                    if t > 6.2 { cursor = path(t, [(6.2, CGPoint(x: 600, y: 150)), (6.7, box("Write the"))]) }
                case ..<10.8:
                    let local = t - 7.4
                    if local < 0.5 { keycap = ("⌘ T", local) } else { keycap = ("⌘ T", local) }
                    if local < 0.55 {
                        image = noteImage("tabs-0") {}
                    } else if local < 2.6 {
                        let p = min(1, max(0, (local - 0.75) / 1.6))
                        let count = Int(Double(ideas.count) * p)
                        image = noteImage("tabs-ideas-\(count)") {
                            if c.note.pages.count == 1 { c.newPage() }
                            render.setText(c, String(ideas.prefix(count)))
                        }
                    } else {
                        image = noteImage("tabs-back") { c.selectPage(0) }
                        cursor = path(t, [(9.6, CGPoint(x: 600, y: 150)), (10.0, tabCenter(0, of: 2))])
                    }
                    if local > 2.0 && local < 2.6 { cursor = path(t, [(9.4, CGPoint(x: 600, y: 150)), (10.0, tabCenter(0, of: 2))]) }
                default:
                    // Select "the demo", the bar appears, bold, then red.
                    let local = t - 10.8
                    if local < 0.6 {
                        image = noteImage("fmt-0") { c.textView.setSelectedRange(NSRange(location: 0, length: 0)) }
                        cursor = path(t, [(10.8, tabCenter(0, of: 2)), (11.4, wordPoint("the demo", end: false))])
                    } else {
                        let step = local < 1.9 ? 0 : (local < 2.7 ? 1 : 2)
                        image = noteImage("fmt-sel-\(step)") {
                            render.select(c, "the demo")
                            if step >= 1, !c.textView.selectionStyle.bold { c.textView.toggle(.bold) }
                            if step >= 2, c.textView.selectionStyle.color != .red { c.textView.setTextColor(.red) }
                            if bar == nil { bar = render.formatBar(c); render.select(c, "the demo") }
                        }
                        let sweep = min(1, max(0, (local - 0.6) / 0.5))
                        let from = wordPoint("the demo", end: false), to = wordPoint("the demo", end: true)
                        cursor = CGPoint(x: from.x + (to.x - from.x) * CGFloat(Ease.inOut(sweep)), y: from.y)
                        if local > 1.15 { barState = (local - 1.15, "") }
                        if local > 1.3 {
                            cursor = path(t, [(12.1, to), (12.6, barButton(x: 79)), (13.2, barButton(x: 79)), (13.55, barButton(x: 209))])
                        }
                    }
                }
                let appear = Motion.spring(min(1, max(0, (t - 2.9) / 0.7)))
                let scale = 0.94 + 0.06 * appear
                let size = image.size
                let center = CGPoint(x: noteOrigin.x + size.width / 2, y: noteOrigin.y - size.height / 2)
                ctx.saveGState()
                ctx.setAlpha(CGFloat(min(1, appear * 1.5)))
                ctx.translateBy(x: center.x, y: center.y)
                ctx.scaleBy(x: scale, y: scale)
                render.card(image, at: CGPoint(x: -size.width / 2, y: size.height / 2), ctx: ctx)
                ctx.restoreGState()
                if let (local, _) = barState, let (barImage, offset) = bar {
                    let a = Ease.out(local / 0.2)
                    ctx.saveGState()
                    ctx.setAlpha(CGFloat(a))
                    render.card(barImage, at: CGPoint(x: noteOrigin.x + offset.x, y: noteOrigin.y + offset.y + 4 * (1 - a)), ctx: ctx,
                                radius: 9, plate: NSColor(white: 0.97, alpha: 0.97))
                    ctx.restoreGState()
                }
            } else if t < 19.4 {
                dockScene(t - 14.7, ctx, cursor: &cursor)
            } else {
                // Scene 6: the docked note stays as a tab; All Notes opens.
                if let dock { render.card(dock.tab, at: CGPoint(x: canvas.width - 20, y: 405), ctx: ctx, radius: 0) }
                allNotes(t - 19.4, ctx)
            }

            if let (text, local) = keycap { Keycap.draw(text, center: CGPoint(x: 480, y: 105), local: local, ctx: ctx) }
            if let cursor { Cursor.draw(at: cursor, ctx: ctx) }
        }

        private func dockScene(_ local: Double, _ ctx: CGContext, cursor: inout CGPoint?) {
            let free = noteImage("dock-free") {
                c.textView.setSelectedRange(NSRange(location: 0, length: 0))
                c.panel.makeFirstResponder(nil)
            }
            if dock == nil { dock = render.dockImages(c, edge: .right) }
            guard let dock else { return }
            let size = free.size
            let edge = canvas.width
            let start = CGRect(x: noteOrigin.x, y: noteOrigin.y - size.height, width: size.width, height: size.height)
            let atEdge = CGRect(x: edge - size.width, y: 405 - size.height, width: size.width, height: size.height)
            let tabTop = atEdge.maxY
            let tabRect = CGRect(x: edge - 20, y: tabTop - DockGeometry.tabSize.height, width: 20, height: DockGeometry.tabSize.height)
            let grab = CGPoint(x: start.midX, y: start.maxY - 12)

            switch local {
            case ..<0.5:
                // The pointer goes to the top bar.
                render.card(free, at: CGPoint(x: start.minX, y: start.maxY), ctx: ctx)
                cursor = path(14.7 + local, [(14.7, wordPoint("the demo", end: true)), (15.2, grab)])
            case ..<1.4:
                // Dragged to the right edge.
                let p = Ease.inOut((local - 0.5) / 0.9)
                let r = lerp(start, atEdge, CGFloat(p))
                render.card(free, at: CGPoint(x: r.minX, y: r.maxY), ctx: ctx, alpha: local > 1.15 ? 0.6 : 1)
                cursor = CGPoint(x: r.midX, y: r.maxY - 12)
                if local > 1.1 {
                    Backdrop.ghostTab(ctx, rect: tabRect, color: c.note.color, alpha: Ease.out((local - 1.1) / 0.15))
                }
            case ..<2.0:
                // Let go: it shrinks into the edge like a drawer.
                let p = Motion.spring((local - 1.4) / 0.6)
                let w = size.width + (20 - size.width) * CGFloat(p)
                let h = size.height + (DockGeometry.tabSize.height - size.height) * CGFloat(p)
                let rect = CGRect(x: edge - w, y: tabTop - h, width: w, height: h)
                drawer(dock.open, tab: dock.tab, rect: rect, tabAlpha: min(1, p * 1.6), ctx: ctx)
                cursor = CGPoint(x: atEdge.midX + (1 - CGFloat(p)) * 0, y: atEdge.maxY - 12)
            case ..<2.7:
                render.card(dock.tab, at: CGPoint(x: tabRect.minX, y: tabRect.maxY), ctx: ctx, radius: 0)
                cursor = path(14.7 + local, [(16.7, CGPoint(x: atEdge.midX, y: atEdge.maxY - 12)), (17.3, CGPoint(x: edge - 9, y: tabRect.midY))])
            case ..<3.9:
                // Hover: it slides out; move away: it slides straight back.
                let open = Motion.spring(min(1, (local - 2.7) / 0.45))
                let close = local > 3.45 ? Motion.spring(min(1, (local - 3.45) / 0.3)) : 0
                let p = open * (1 - close)
                let w = 20 + (size.width - 20) * CGFloat(p)
                let h = DockGeometry.tabSize.height + (size.height - DockGeometry.tabSize.height) * CGFloat(p)
                drawer(dock.open, tab: dock.tab, rect: CGRect(x: edge - w, y: tabTop - h, width: w, height: h), tabAlpha: 1 - p, ctx: ctx)
                cursor = local < 3.3 ? CGPoint(x: edge - 9, y: tabRect.midY)
                    : path(14.7 + local, [(18.0, CGPoint(x: edge - 9, y: tabRect.midY)), (18.35, CGPoint(x: edge - 360, y: 180))])
            default:
                render.card(dock.tab, at: CGPoint(x: tabRect.minX, y: tabRect.maxY), ctx: ctx, radius: 0)
                cursor = CGPoint(x: edge - 360, y: 180)
            }
        }

        /// The open note clipped to `rect`, riding its left side like a drawer, with the tab fading in on the edge.
        private func drawer(_ open: NSImage, tab: NSImage, rect: CGRect, tabAlpha: Double, ctx: CGContext) {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: NSColor.black.withAlphaComponent(0.25).cgColor)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.saveGState()
            NSBezierPath(rect: rect).addClip()
            open.draw(in: CGRect(x: rect.minX, y: rect.maxY - open.size.height, width: open.size.width, height: open.size.height),
                      from: .zero, operation: .sourceOver, fraction: CGFloat(1 - tabAlpha * 0.7))
            ctx.restoreGState()
            tab.draw(in: CGRect(x: rect.maxX - 20, y: rect.maxY - tab.size.height, width: 20, height: tab.size.height),
                     from: .zero, operation: .sourceOver, fraction: CGFloat(tabAlpha))
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }

        private func allNotes(_ local: Double, _ ctx: CGContext) {
            if manager == nil {
                manager = render.managerImage(dark: false, notes: render.sampleLibrary(), select: nil)
            }
            guard let manager else { return }
            let s = Motion.spring(min(1, local / 0.6))
            let scale = (0.9 + 0.1 * s) * 0.74
            let w = manager.size.width * scale, h = manager.size.height * scale
            ctx.saveGState()
            ctx.setAlpha(CGFloat(min(1, s * 1.5)))
            render.card(manager, at: CGPoint(x: (canvas.width - w) / 2, y: 228 + h / 2), ctx: ctx, radius: 11, scale: scale)
            ctx.restoreGState()
        }

        // MARK: Where things are on the note (canvas points)

        /// The checkbox in front of a checklist line.
        private func box(_ text: String) -> CGPoint {
            let p = wordPoint(text, end: false)
            return CGPoint(x: p.x - 13, y: p.y)
        }

        private func tabCenter(_ i: Int, of n: Int) -> CGPoint {
            let room = noteSize.width - 12 - 22 - 3 * CGFloat(n)
            let w = max(34, min(150, room / CGFloat(n)))
            return CGPoint(x: noteOrigin.x + 6 + CGFloat(i) * (w + 3) + w / 2, y: noteOrigin.y - headerHeight - pageBarHeight / 2)
        }

        private func wordPoint(_ word: String, end: Bool) -> CGPoint {
            let tv = c.textView
            let r = (tv.string as NSString).range(of: word)
            guard r.location != NSNotFound, let lm = tv.layoutManager, let tc = tv.textContainer else { return CGPoint(x: 480, y: 270) }
            let glyphs = lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
            var rect = lm.boundingRect(forGlyphRange: glyphs, in: tc)
            rect = rect.offsetBy(dx: tv.textContainerOrigin.x, dy: tv.textContainerOrigin.y)
            // Text view coordinates are flipped; convert to the note's top-left.
            let inRoot = tv.convert(rect, to: c.root)
            let x = end ? inRoot.maxX : inRoot.minX
            return CGPoint(x: noteOrigin.x + x, y: noteOrigin.y - (c.root.bounds.height - inRoot.midY))
        }

        private func barButton(x: CGFloat) -> CGPoint {
            guard let (image, offset) = bar else { return CGPoint(x: 480, y: 300) }
            return CGPoint(x: noteOrigin.x + offset.x + x, y: noteOrigin.y + offset.y - image.size.height / 2)
        }

        private func path(_ t: Double, _ points: [(Double, CGPoint)]) -> CGPoint {
            guard let first = points.first else { return .zero }
            if t <= first.0 { return first.1 }
            for (a, b) in zip(points, points.dropFirst()) where t <= b.0 {
                let p = CGFloat(Ease.inOut((t - a.0) / (b.0 - a.0)))
                return CGPoint(x: a.1.x + (b.1.x - a.1.x) * p, y: a.1.y + (b.1.y - a.1.y) * p)
            }
            return points.last!.1
        }

        private func lerp(_ a: CGRect, _ b: CGRect, _ p: CGFloat) -> CGRect {
            CGRect(x: a.minX + (b.minX - a.minX) * p, y: a.minY + (b.minY - a.minY) * p,
                   width: a.width + (b.width - a.width) * p, height: a.height + (b.height - a.height) * p)
        }
    }

    // MARK: Drawing helpers

    fileprivate func appIcon() -> NSImage {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build/BetterSticky.iconset/icon_512x512@2x.png")
        return NSImage(contentsOf: url) ?? NSImage(systemSymbolName: "note.text", accessibilityDescription: nil)!
    }

    /// Draws an image with a soft window shadow. `at` is its top-left corner, y up.
    fileprivate func card(_ image: NSImage, at topLeft: CGPoint, ctx: CGContext, radius: CGFloat = 10, plate: NSColor? = nil,
                          alpha: CGFloat = 1, scale: CGFloat = 1) {
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let rect = CGRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: NSColor.black.withAlphaComponent(0.28).cgColor)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        let shape = radius > 0 ? NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius) : NSBezierPath(rect: rect)
        if let plate {
            plate.setFill()
            shape.fill()
        }
        ctx.saveGState()
        shape.addClip()
        image.draw(in: rect)
        ctx.restoreGState()
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    fileprivate func drawImage(size: CGSize, scale: CGFloat, _ draw: (CGContext) -> Void) -> NSImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = context
        draw(context.cgContext)
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        return image
    }

    private func crop(_ image: NSImage, _ rect: CGRect) -> NSImage {
        drawImage(size: rect.size, scale: 2) { _ in
            image.draw(in: CGRect(origin: .zero, size: rect.size), from: rect, operation: .copy, fraction: 1)
        }
    }

    private func save(_ image: NSImage, _ name: String) throws {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: out.appendingPathComponent(name))
    }

    private func writeGIF(_ frames: [CGImage], to url: URL, width: Int, delay: Double) throws {
        guard let first = frames.first,
              let dest = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, frames.count, nil) else { return }
        let height = width * first.height / first.width
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for frame in frames {
            guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { continue }
            ctx.interpolationQuality = .high
            ctx.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
            if let small = ctx.makeImage() {
                CGImageDestinationAddImage(dest, small, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
            }
        }
        CGImageDestinationFinalize(dest)
    }
}

// MARK: - Pieces of the pictures

private enum Ink {
    static let dark = NSColor(srgbRed: 0.13, green: 0.12, blue: 0.10, alpha: 1)
    static let mid = NSColor(srgbRed: 0.36, green: 0.33, blue: 0.28, alpha: 1)
    static let accent = NSColor(srgbRed: 0.85, green: 0.33, blue: 0.30, alpha: 1)
}

private enum Ease {
    static func out(_ t: Double) -> Double { let x = min(1, max(0, t)); return 1 - pow(1 - x, 3) }
    static func inOut(_ t: Double) -> Double { let x = min(1, max(0, t)); return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
}

private enum Text {
    static func attributes(size: CGFloat, weight: NSFont.Weight, color: NSColor, lineSpacing: CGFloat = 0,
                           alignment: NSTextAlignment = .left, shadow: Bool = false) -> [NSAttributedString.Key: Any] {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        let font = NSFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: size) ?? base
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        paragraph.alignment = alignment
        var a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph, .kern: -0.2]
        if shadow {
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(0.35 * color.alphaComponent)
            s.shadowBlurRadius = 12
            s.shadowOffset = NSSize(width: 0, height: -2)
            a[.shadow] = s
        }
        return a
    }

    /// Left-aligned text whose first baseline-ish top sits at `at.y`.
    static func draw(_ text: String, at: CGPoint, size: CGFloat, weight: NSFont.Weight, color: NSColor, lineSpacing: CGFloat = 0) {
        let s = NSAttributedString(string: text, attributes: attributes(size: size, weight: weight, color: color, lineSpacing: lineSpacing))
        s.draw(at: at)
    }

    static func center(_ text: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor, width: CGFloat, shadow: Bool = false) {
        let s = NSAttributedString(string: text, attributes: attributes(size: size, weight: weight, color: color, alignment: .center, shadow: shadow))
        let h = s.size().height
        s.draw(in: CGRect(x: 0, y: y - h / 2, width: width, height: h + 4))
    }
}

private enum Pill {
    static func draw(_ text: String, center: CGPoint, size: CGFloat, alpha: Double, ctx: CGContext) {
        let s = NSAttributedString(string: text, attributes: Text.attributes(size: size, weight: .semibold, color: NSColor.white.withAlphaComponent(alpha)))
        let ts = s.size()
        let rect = CGRect(x: center.x - ts.width / 2 - 20, y: center.y - ts.height / 2 - 10, width: ts.width + 40, height: ts.height + 20)
        Ink.dark.withAlphaComponent(alpha * 0.92).setFill()
        NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
        s.draw(at: CGPoint(x: rect.minX + 20, y: rect.minY + 10))
    }
}

private enum Keycap {
    static func draw(_ text: String, center: CGPoint, local: Double, ctx: CGContext) {
        let a = min(Ease.out(local / 0.2), Ease.out((1.4 - local) / 0.3))
        guard a > 0 else { return }
        let press = local > 0.3 && local < 0.45 ? 0.94 : 1.0
        let s = NSAttributedString(string: text, attributes: Text.attributes(size: 28, weight: .semibold, color: Ink.dark.withAlphaComponent(a)))
        let ts = s.size()
        let w = (ts.width + 36) * press, h = (ts.height + 20) * press
        let rect = CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 14, color: NSColor.black.withAlphaComponent(0.3 * a).cgColor)
        NSColor.white.withAlphaComponent(0.96 * a).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12).fill()
        ctx.restoreGState()
        s.draw(at: CGPoint(x: center.x - ts.width / 2, y: center.y - ts.height / 2))
    }
}

private enum Cursor {
    static func draw(at p: CGPoint, ctx: CGContext) {
        // The classic arrow, tip at `p`.
        let pts: [CGPoint] = [(0, 0), (0, -17), (4.2, -13), (7, -19.6), (9.6, -18.5), (6.8, -12), (12.2, -12)].map { CGPoint(x: p.x + $0.0, y: p.y + $0.1) }
        let path = NSBezierPath()
        path.move(to: pts[0])
        pts.dropFirst().forEach(path.line(to:))
        path.close()
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1.5), blur: 3, color: NSColor.black.withAlphaComponent(0.4).cgColor)
        NSColor.black.setFill()
        path.fill()
        ctx.restoreGState()
        NSColor.white.setStroke()
        path.lineWidth = 1.3
        path.lineJoinStyle = .round
        path.stroke()
    }
}

private enum Backdrop {
    static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    /// A soft, colourful wallpaper.
    static func desktop(_ ctx: CGContext, size: CGSize, dark: Bool) {
        let colors = dark
            ? [rgb(0.10, 0.11, 0.22), rgb(0.24, 0.15, 0.33), rgb(0.42, 0.22, 0.30)]
            : [rgb(0.36, 0.47, 0.86), rgb(0.66, 0.50, 0.86), rgb(0.98, 0.66, 0.55)]
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 0.55, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: size.width, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        blob(ctx, center: CGPoint(x: size.width * 0.82, y: size.height * 0.85), radius: size.width * 0.45,
             color: dark ? rgb(0.45, 0.25, 0.55, 0.45) : rgb(1.0, 0.80, 0.62, 0.55))
        blob(ctx, center: CGPoint(x: size.width * 0.1, y: size.height * 0.1), radius: size.width * 0.4,
             color: dark ? rgb(0.15, 0.30, 0.50, 0.45) : rgb(0.45, 0.80, 0.95, 0.45))
    }

    static func blob(_ ctx: CGContext, center: CGPoint, radius: CGFloat, color: CGColor) {
        let clear = color.copy(alpha: 0)!
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [color, clear] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }

    static func cream(_ ctx: CGContext, size: CGSize) {
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                           colors: [rgb(1.0, 0.985, 0.94), rgb(1.0, 0.93, 0.78)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: size.width * 0.6, y: 0), options: [.drawsAfterEndLocation])
        blob(ctx, center: CGPoint(x: size.width * 0.9, y: size.height * 0.1), radius: size.width * 0.35, color: rgb(1.0, 0.80, 0.55, 0.35))
    }

    /// A thin menu bar with the app's icon and a clock.
    static func menuBar(_ ctx: CGContext, size: CGSize, dark: Bool, compact: Bool = false) {
        let h: CGFloat = compact ? 20 : 26
        let bar = CGRect(x: 0, y: size.height - h, width: size.width, height: h)
        (dark ? NSColor(white: 0.08, alpha: 0.45) : NSColor(white: 1, alpha: 0.32)).setFill()
        bar.fill()
        let ink = dark ? NSColor.white : NSColor(white: 0.08, alpha: 1)
        let font = NSFont.systemFont(ofSize: compact ? 11 : 13, weight: .medium)
        let clock = NSAttributedString(string: "Tue 9:41", attributes: [.font: font, .foregroundColor: ink])
        let cs = clock.size()
        clock.draw(at: CGPoint(x: size.width - cs.width - 14, y: bar.midY - cs.height / 2))
        if let icon = NSImage(systemSymbolName: "note.text", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: compact ? 12 : 14, weight: .medium)) {
            let tinted = NSImage(size: icon.size, flipped: false) { r in icon.draw(in: r); ink.set(); r.fill(using: .sourceAtop); return true }
            tinted.draw(at: CGPoint(x: size.width - cs.width - 30 - icon.size.width, y: bar.midY - icon.size.height / 2), from: .zero, operation: .sourceOver, fraction: 1)
        }
        for (i, w) in [CGFloat(16), 16, 18].enumerated() {
            let x = size.width - cs.width - 60 - icon(i) - w
            NSBezierPath(roundedRect: CGRect(x: x, y: bar.midY - 5, width: w, height: 10), xRadius: 3, yRadius: 3).fill(ink.withAlphaComponent(0.55))
        }
        func icon(_ i: Int) -> CGFloat { CGFloat(i) * 28 }
    }

    /// Some other app's window in the background, so the notes clearly float over it.
    static func appWindow(_ ctx: CGContext, _ rect: CGRect, dark: Bool) {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 40, color: NSColor.black.withAlphaComponent(0.3).cgColor)
        let shape = NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12)
        (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.985, alpha: 1)).setFill()
        shape.fill()
        ctx.restoreGState()
        let title = CGRect(x: rect.minX, y: rect.maxY - 36, width: rect.width, height: 36)
        ctx.saveGState()
        shape.addClip()
        (dark ? NSColor(white: 0.21, alpha: 1) : NSColor(white: 0.94, alpha: 1)).setFill()
        title.fill()
        ctx.restoreGState()
        for (i, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            color.withAlphaComponent(0.9).setFill()
            NSBezierPath(ovalIn: CGRect(x: rect.minX + 14 + CGFloat(i) * 20, y: title.midY - 6, width: 12, height: 12)).fill()
        }
        let line = dark ? NSColor(white: 1, alpha: 0.1) : NSColor(white: 0, alpha: 0.07)
        var y = title.minY - 34
        let widths: [CGFloat] = [0.55, 0.9, 0.82, 0.88, 0.4, 0.86, 0.9, 0.7, 0.92, 0.6, 0.84, 0.5]
        for w in widths where y > rect.minY + 24 {
            NSBezierPath(roundedRect: CGRect(x: rect.minX + 32, y: y, width: (rect.width - 64) * w, height: 9), xRadius: 4.5, yRadius: 4.5).fill(line)
            y -= 24
        }
    }

    static func ghostTab(_ ctx: CGContext, rect: CGRect, color: NoteColor, alpha: Double) {
        color.swatch.withAlphaComponent(0.55 * alpha).setFill()
        let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
        path.fill()
    }
}

private extension NSBezierPath {
    func fill(_ color: NSColor) {
        color.setFill()
        fill()
    }
}

/// Writes frames to an H.264 movie.
private final class Film {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let pixels: CGSize
    private let fps: Int32

    init(url: URL, pixels: CGSize, fps: Int) throws {
        self.pixels = pixels
        self.fps = Int32(fps)
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(pixels.width),
            AVVideoHeightKey: Int(pixels.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 9_000_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: fps * 2
            ]
        ])
        input.expectsMediaDataInRealTime = false
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(pixels.width),
            kCVPixelBufferHeightKey as String: Int(pixels.height)
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
    }

    /// Draws one frame (in points, at 2×) and returns it as an image too.
    func frame(at index: Int, draw: (CGContext) -> Void) throws -> CGImage? {
        guard let pool = adaptor.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        guard let buffer else { throw CocoaError(.fileWriteUnknown) }
        CVPixelBufferLockBaseAddress(buffer, [])
        let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(pixels.width), height: Int(pixels.height),
                            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: 2, y: 2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        draw(ctx)
        NSGraphicsContext.restoreGraphicsState()
        let image = ctx.makeImage()
        CVPixelBufferUnlockBaseAddress(buffer, [])
        while !input.isReadyForMoreMediaData { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: fps))
        return image
    }

    func finish() throws {
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        while done.wait(timeout: .now() + 0.01) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        if let error = writer.error { throw error }
    }
}
