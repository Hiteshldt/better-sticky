import AppKit
import XCTest
@testable import BetterSticky

/// Drives a real note window: tabs, folding, docking and the spring animations.
final class NoteWindowTests: XCTestCase {
    private func wait(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func testTabsFoldDockAndPeek() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let start = NSRect(x: screen.midX - 150, y: screen.midY - 120, width: 300, height: 240).integral
        let c = NoteController(note: Note(text: "First", frame: Rect(start)), app: nil)
        defer { c.teardown() }
        c.show(focus: false)
        wait(0.3)
        XCTAssertEqual(c.panel.frame, start)

        // Tabs
        c.newPage()
        c.textView.insertText("Second", replacementRange: c.textView.selectedRange())
        XCTAssertEqual(c.note.pages.map(\.text), ["First", "Second"])
        XCTAssertTrue(c.root.card.showsPages)
        XCTAssertEqual(c.root.card.pageBar.titles, ["First", "Second"])
        c.selectPage(0)
        XCTAssertEqual(c.textView.string, "First")
        c.movePage(from: 0, to: 1)
        XCTAssertEqual(c.note.pages.map(\.text), ["Second", "First"])
        XCTAssertEqual(c.note.current, 1, "the tab being shown stays selected when moved")
        c.cyclePage(1)
        XCTAssertEqual(c.textView.string, "Second")
        c.closePage(1)
        XCTAssertEqual(c.note.pages.map(\.text), ["Second"])
        XCTAssertFalse(c.root.card.showsPages)

        // Fold and unfold
        c.toggleCollapse()
        wait(0.6)
        XCTAssertEqual(c.panel.frame.height, headerHeight)
        XCTAssertEqual(c.panel.frame.maxY, start.maxY)
        XCTAssertNil(c.root.pin)
        c.toggleCollapse()
        wait(0.6)
        XCTAssertEqual(c.panel.frame, start)
        XCTAssertFalse(c.root.card.scroll.isHidden)

        // Dock to the right edge, peek out, slide back
        let nsScreen = try XCTUnwrap(NSScreen.main)
        c.dock(.right, screen: nsScreen, centerY: start.maxY - 46)
        wait(0.7)
        XCTAssertEqual(c.panel.frame.size, DockGeometry.tabSize)
        XCTAssertEqual(c.panel.frame.maxX, screen.maxX)
        XCTAssertEqual(c.root.mode, .tab)
        XCTAssertTrue(c.root.card.isHidden)

        c.peek(focus: true)  // as if clicked: a hover-only peek closes once the pointer (outside, in tests) leaves
        wait(0.7)
        XCTAssertEqual(c.panel.frame.size, start.size)
        XCTAssertEqual(c.panel.frame.maxX, screen.maxX)
        XCTAssertEqual(c.root.mode, .note)
        XCTAssertNil(c.root.pin)
        XCTAssertEqual(c.root.card.frame.size, start.size)

        c.retract()
        wait(0.7)
        XCTAssertEqual(c.panel.frame.size, DockGeometry.tabSize)
        XCTAssertEqual(c.root.mode, .tab)

        // Interrupt a peek half way with a retract: it must still end up as a tab.
        c.peek(focus: false)
        wait(0.08)
        c.retract()
        wait(0.7)
        XCTAssertEqual(c.panel.frame.size, DockGeometry.tabSize)
        XCTAssertTrue(c.root.card.isHidden)

        c.undockFromMenu()
        wait(0.7)
        XCTAssertNil(c.note.dock)
        XCTAssertEqual(c.panel.frame.size, start.size)
        XCTAssertEqual(c.root.mode, .note)
        XCTAssertFalse(c.root.card.isHidden)
        XCTAssertTrue(c.root.tab.isHidden)
        XCTAssertEqual(c.note.frame.cg.size, start.size, "animations never write their in-between sizes into the note")
    }
}

/// Dragging notes to a screen edge, and the keyboard shortcuts, through the same calls the mouse and keyboard make.
final class NoteDragAndKeyTests: XCTestCase {
    private func wait(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func bigNote(_ screen: NSRect) -> NoteController {
        let start = NSRect(x: (screen.midX - 300).rounded(), y: (screen.midY - 260).rounded(), width: 600, height: 520)
        let c = NoteController(note: Note(text: "Big", frame: Rect(start)), app: nil)
        c.show(focus: false)
        wait(0.3)
        return c
    }

    /// Drags by the middle of the top bar, the way people grab a big note, until its left side is `past` points beyond the screen edge.
    private func dragLeft(_ c: NoteController, screen: NSRect, past: CGFloat) {
        let f = c.panel.frame
        var mouse = NSPoint(x: f.midX, y: f.maxY - 10)
        let endX = mouse.x - (f.minX - screen.minX) - past
        c.beginDrag(at: mouse)
        while mouse.x > endX {
            mouse.x = max(endX, mouse.x - 15)
            c.continueDrag(at: mouse)
        }
        c.endDrag(at: mouse)
        wait(0.7)
    }

    func testBigNoteDocksAsSoonAsItIsPushedPastTheEdge() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let c = bigNote(screen)
        defer { c.teardown() }
        dragLeft(c, screen: screen, past: 14)
        XCTAssertEqual(c.note.dock, .left)
        XCTAssertEqual(c.panel.frame.size, DockGeometry.tabSize)
        XCTAssertEqual(c.panel.frame.minX, screen.minX)
        XCTAssertEqual(c.note.frame.cg.size, NSSize(width: 600, height: 520), "the note keeps its size for when it slides out")
    }

    func testNoteLeftFlushAgainstTheEdgeStaysPut() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let c = bigNote(screen)
        defer { c.teardown() }
        dragLeft(c, screen: screen, past: 0)
        XCTAssertNil(c.note.dock)
        XCTAssertEqual(c.note.frame.cg.minX, screen.minX)
    }

    func testColourDotGrabShrinksToChipAndDocks() throws {
        _ = NSApplication.shared
        let nsScreen = try XCTUnwrap(NSScreen.main)
        let screen = nsScreen.visibleFrame
        let c = bigNote(screen)
        defer { c.teardown() }
        let f = c.panel.frame
        var mouse = NSPoint(x: f.minX + 15, y: f.maxY - 13)
        c.beginChipDrag(at: mouse)
        wait(0.4)
        XCTAssertEqual(c.root.mode, .tab)
        XCTAssertEqual(c.panel.frame.size, DockGeometry.tabSize, "grabbing the dot shrinks the note to its tab")

        // Dropped in the middle: opens back up with the dot under the pointer.
        mouse = NSPoint(x: screen.midX, y: screen.midY + 100)
        c.continueDrag(at: mouse)
        c.endDrag(at: mouse)
        wait(0.6)
        XCTAssertNil(c.note.dock)
        XCTAssertEqual(c.root.mode, .note)
        XCTAssertEqual(c.panel.frame.size, NSSize(width: 600, height: 520))
        XCTAssertEqual(c.panel.frame.minX, mouse.x - 15, accuracy: 1)

        // Carried near the right edge (not all the way): docks there.
        c.beginChipDrag(at: mouse)
        mouse = NSPoint(x: nsScreen.frame.maxX - 60, y: screen.midY)
        for step in 1...10 {
            c.continueDrag(at: NSPoint(x: screen.midX + (mouse.x - screen.midX) * CGFloat(step) / 10, y: mouse.y))
            wait(0.02)
        }
        c.endDrag(at: mouse)
        wait(0.7)
        XCTAssertEqual(c.note.dock, .right)
        XCTAssertEqual(c.panel.frame.size, DockGeometry.tabSize)
        XCTAssertEqual(c.panel.frame.maxX, screen.maxX)
        XCTAssertEqual(c.note.frame.cg.size, NSSize(width: 600, height: 520))

        c.peek(focus: true)
        wait(0.7)
        XCTAssertEqual(c.panel.frame.size, NSSize(width: 600, height: 520))
        XCTAssertEqual(c.root.mode, .note)
    }

    private func press(_ c: NoteController, _ key: String, _ flags: NSEvent.ModifierFlags, keyCode: UInt16 = 0, shifted: String? = nil) -> Bool {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                     windowNumber: c.panel.windowNumber, context: nil,
                                     characters: shifted ?? key, charactersIgnoringModifiers: shifted ?? key,
                                     isARepeat: false, keyCode: keyCode)!
        return c.panel.performKeyEquivalent(with: event)
    }

    func testTabShortcuts() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let c = NoteController(note: Note(text: "One", frame: Rect(NSRect(x: screen.midX, y: screen.midY, width: 300, height: 240))), app: nil)
        defer { c.teardown() }
        c.show(focus: true)
        wait(0.2)

        XCTAssertTrue(press(c, "t", .command, keyCode: 17))
        c.textView.insertText("Two", replacementRange: c.textView.selectedRange())
        XCTAssertTrue(press(c, "t", .command, keyCode: 17))
        c.textView.insertText("Three", replacementRange: c.textView.selectedRange())
        XCTAssertEqual(c.note.pages.map(\.text), ["One", "Two", "Three"])
        XCTAssertEqual(c.note.current, 2)

        XCTAssertTrue(press(c, "1", .command, keyCode: 18))
        XCTAssertEqual(c.note.current, 0)
        XCTAssertTrue(press(c, "9", .command, keyCode: 25))
        XCTAssertEqual(c.note.current, 2, "⌘9 is the last tab")
        XCTAssertTrue(press(c, "]", [.command, .shift], keyCode: 30, shifted: "}"))
        XCTAssertEqual(c.note.current, 0, "⇧⌘] wraps round to the first tab")
        XCTAssertTrue(press(c, "[", [.command, .shift], keyCode: 33, shifted: "{"))
        XCTAssertEqual(c.note.current, 2)
        XCTAssertTrue(press(c, "\u{F702}", [.command, .option, .function], keyCode: 123))
        XCTAssertEqual(c.note.current, 1, "⌥⌘← goes to the previous tab")
        XCTAssertTrue(press(c, "\u{F703}", [.command, .option, .function], keyCode: 124))
        XCTAssertEqual(c.note.current, 2)

        // ⌘W closes the tab; ⇧⌘T brings it back where it was.
        XCTAssertTrue(press(c, "1", .command, keyCode: 18))
        XCTAssertTrue(press(c, "w", .command, keyCode: 13))
        XCTAssertEqual(c.note.pages.map(\.text), ["Two", "Three"])
        XCTAssertTrue(c.canReopenPage)
        XCTAssertTrue(press(c, "t", [.command, .shift], keyCode: 17, shifted: "T"))
        XCTAssertEqual(c.note.pages.map(\.text), ["One", "Two", "Three"])
        XCTAssertEqual(c.note.current, 0)
        XCTAssertEqual(c.textView.string, "One")
        XCTAssertFalse(c.canReopenPage)
    }
}

final class HoverPeekTests: XCTestCase {
    /// Opened by hovering and never clicked: it slides back straight away once the pointer is elsewhere.
    func testHoverPeekClosesQuicklyWhenThePointerIsAway() throws {
        _ = NSApplication.shared
        let nsScreen = try XCTUnwrap(NSScreen.main)
        let screen = nsScreen.visibleFrame
        // Dock on the edge the pointer is furthest from, so it is surely outside the open note.
        let edge: DockEdge = NSEvent.mouseLocation.x > screen.midX ? .left : .right
        let c = NoteController(note: Note(text: "Hover", frame: Rect(NSRect(x: screen.midX, y: screen.midY, width: 280, height: 220))), app: nil)
        defer { c.teardown() }
        c.show(focus: false)
        c.dock(edge, screen: nsScreen, centerY: screen.midY)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        c.peek(focus: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.75))
        XCTAssertFalse(c.peeking, "closed within about half a second of opening")
        XCTAssertEqual(c.panel.frame.size, DockGeometry.tabSize)
    }
}
